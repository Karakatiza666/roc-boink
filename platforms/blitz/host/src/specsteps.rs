//! The spec driver of the Blitz host (docs/BOINK_SPECS.md 6.2, step SP3): `app --boink-spec
//! FILE [--boink-check]`, where FILE holds the canonical step lines of one `.scm` spec for the
//! Blitz runner (`tests/spec/emit.roc --host blitz --driver`, `Emit.driver`). It prints the
//! spec's verdict lines (BOINK_SPECS 3.4), the lines every runner prints.
//!
//! Test-only: compiled only with the cargo feature `spec` (`scripts/blitz.sh spec-host`, the
//! host in `platforms/blitz/targets/spec/`), so the release hosts pay 0 B for it.
//!
//! The app runs on the headless Blitz harness (`uiscript`, a child module of it): a real
//! Blitz document with no window, the bundled font, synthetic input through Blitz's event
//! driver and the router, the render law and the engine's debug check after every step
//! (`Run::settle`). One verb per step: each line is a canonical step (`Emit.step`), read
//! positionally with the script tokenizer, then ` # L:C`, its place in the `.scm`. The steps
//! it reads are `Step.blitz_runs`; `Step.refusal` refuses the others before a run. The host
//! steps without a locator (`size`, `scheme`, `motion`, `ime`, `wait`, `screenshot`, `mark`,
//! `delta`, `labels`) and `(host ...)` lines (BOINK_SPECS 6.3: the harness's vocabulary and the
//! task layer's, `route`, `ws`, `expect running` ...) are the harness's own verbs; `wheel`,
//! `drag`, `expect-rect` and `bench wheel` take a spec locator; `advance` moves the
//! simulation's clock too; `until` repeats a check as the harness's `until`. The typed parity
//! checks (`expect-css`, `-animating`, `-animations`, `-keyframes`, `-frames`, `-scroll`,
//! `-entry`; BOINK_SPECS 6.5) are the harness checks of the same meaning, on a spec locator.
//! `dispatch` (SP4e, BOINK_SPECS 6.10) runs the element's own handler for an event with the
//! step's data, no input through Blitz (the task scripts' `fire` and `type`, as the DVUI driver
//! runs them). The task layer's trace in the simulation (`  @T ...` lines) goes to standard
//! error after each step and at the end, with the run's hole calls (`[host] calls N`).
//!
//! The setup: `args` (the init flags), `seed N` (the task layer's simulation with seed N, the
//! old `sim N`; without it the task layer is real, as in the harness, and a first step `host
//! real` starts it, as the old `real` line), `file NAME TYPE TEXT` (a file of the simulated
//! file system, the old `file PATH "text"`, and a file the `files` and `drop` steps pick), and
//! `local-storage K V` and `session-storage K V` (the store before the start; `store.rs`).
//!
//! Storage and picked files (BOINK_SPECS 6.13; `store.rs` in spec mode): `files LOC NAME...`
//! gives the setup's files handles and the file input LOC its `change` with the first one's
//! line, `drop` runs the input's `drop` handlers first; `expect-storage`, `expect-no-storage`
//! read the local area; `expect-saved NAME TEXT` the bytes of the last save to NAME (saves are
//! recorded, no dialog); `reload` starts the app again in this process (`Spec::reload`). An
//! `every` subscription ticks on the spec's clock at `advance` (`Spec::tick_every`).
//!
//! Locators, in every open window (the main one first), in document order:
//!
//! ```text
//! role R "N"    the AccessKit role Blitz gives the element (its ARIA name) and its
//!               accessible name (Blitz's `accessible_name`), on an element with a box
//! label "T"     `aria-label`, or the accessible name of a form field (`<label>` for or around)
//! text "T"      the deepest elements whose whole text is T (whitespace collapsed)
//! test-id "T"   the `data-testid` attribute
//! css "SEL"     Blitz's `query_selector_all`
//! ```
//!
//! Without `@n` a locator must match one element; `@n` (zero-based) picks one.
//!
//! Exit status: 0 when every step passed, 1 when one failed, 2 on a bad file, 3 when the end
//! was not clean (live Roc allocations, nodes or windows left, tasks left; on stdout as `FAIL`
//! lines after the verdict).

use super::*;
use accesskit::Role;

enum By {
    Role(String, String),
    Label(String),
    Text(String),
    TestId(String),
    Css(String),
}

struct Loc {
    by: By,
    nth: Option<usize>,
}

/// Collapse each run of whitespace to one space and trim (the native runner's `Dom.normalize`).
fn normalize(s: &str) -> String {
    s.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// The ARIA name of an AccessKit role Blitz gives (`role_from_name` in Blitz's
/// accessibility.rs, and the implicit roles of its elements).
fn aria_name(role: Role) -> Option<&'static str> {
    Some(match role {
        Role::Button | Role::DefaultButton => "button",
        Role::Link => "link",
        Role::CheckBox => "checkbox",
        Role::RadioButton => "radio",
        Role::Switch => "switch",
        Role::TextInput | Role::MultilineTextInput | Role::EmailInput | Role::PasswordInput | Role::PhoneNumberInput | Role::UrlInput => "textbox",
        Role::SearchInput => "searchbox",
        Role::NumberInput | Role::SpinButton => "spinbutton",
        Role::ComboBox => "combobox",
        Role::ListBox => "listbox",
        Role::ListBoxOption => "option",
        Role::Slider => "slider",
        Role::Heading => "heading",
        Role::List => "list",
        Role::ListItem => "listitem",
        Role::Image => "img",
        Role::Dialog => "dialog",
        Role::AlertDialog => "alertdialog",
        Role::Alert => "alert",
        Role::Status => "status",
        Role::Tab => "tab",
        Role::TabList => "tablist",
        Role::TabPanel => "tabpanel",
        Role::Menu => "menu",
        Role::MenuBar => "menubar",
        Role::MenuItem => "menuitem",
        Role::MenuItemCheckBox => "menuitemcheckbox",
        Role::MenuItemRadio => "menuitemradio",
        Role::ProgressIndicator => "progressbar",
        Role::Table => "table",
        Role::Row => "row",
        Role::Cell => "cell",
        Role::ColumnHeader => "columnheader",
        Role::RowHeader => "rowheader",
        Role::Grid => "grid",
        Role::GridCell => "gridcell",
        Role::Tree => "tree",
        Role::TreeItem => "treeitem",
        Role::Group => "group",
        Role::RadioGroup => "radiogroup",
        Role::Toolbar => "toolbar",
        Role::Navigation => "navigation",
        Role::Main => "main",
        Role::Banner => "banner",
        Role::ContentInfo => "contentinfo",
        Role::Complementary => "complementary",
        Role::Form => "form",
        Role::Region => "region",
        Role::Search => "search",
        Role::Article => "article",
        Role::Tooltip => "tooltip",
        Role::Log => "log",
        Role::Timer => "timer",
        Role::Splitter => "separator",
        Role::ScrollBar => "scrollbar",
        _ => return None,
    })
}

/// A step line: the canonical step (without its place), its place and its tokens.
struct Line {
    step: String,
    place: String,
    t: Tokens,
}

struct Spec {
    r: Run,
    /// `applied` (ops applied since the start) when the last action step began.
    ops0: usize,
    /// The counters before the last action step (`expect-react`'s window; the start first).
    base: Counted,
    /// The run has the engine's debug check (`--boink-check`).
    check: bool,
    /// The `react` lines of a checkpoint, printed after its verdict line.
    said: Vec<String>,
    /// The init flags (`args`), for `reload`.
    flags: String,
    /// The spec's virtual clock of the `every` subscriptions (ms since the start): `advance`
    /// ticks each at the multiples of its period, as the web runner's test clock and the
    /// native runner (BOINK_SPECS 6.2); a real `wait` or `until` still ticks them on the wall
    /// clock, as the harness's `wait`.
    vnow: u64,
    /// The next virtual tick of each `every` subscription (block, index) seen.
    every_next: HashMap<(u64, u32), u64>,
    /// RT11: the outcome of the last `close-window`: `close` (a leave guard held it) or `none`.
    close_held: &'static str,
}

/// The kinds of an `expect-react` checkpoint in the order of its `react` lines, each with
/// whether it is a gauge (a value at the checkpoint, not a difference): `Step.react_kinds`
/// (docs/BOINK_SPECS.md 17.2).
const REACT_KINDS: [(&str, bool); 13] = [
    ("calls", false),
    ("keys", false),
    ("ix", false),
    ("awaits", false),
    ("settles", false),
    ("updates", false),
    ("writes", false),
    ("starts", false),
    ("cancels", false),
    ("ends", false),
    ("running", true),
    ("blocks", true),
    ("holes", false),
];

/// The counters `expect-react` reads (RT1b, docs/BOINK_SPECS.md 17.4), each since the start
/// (a gauge: its value now): the engine's (`engine::counts`, RT1a), the ops applied, the task
/// layer's, and the hole calls per bucket (`KIND READS`).
#[derive(Default)]
struct Counted {
    values: Vec<(&'static str, u64)>,
    holes: Vec<(String, u64)>,
}

impl Counted {
    fn now() -> Counted {
        view::flush();
        let c = engine::counts();
        let t = tasks::counts();
        let values = vec![
            ("calls", c.calls),
            ("keys", c.keys),
            ("ix", c.ix),
            ("awaits", c.awaits),
            ("settles", c.settles),
            ("updates", c.updates),
            ("writes", view::v().applied as u64),
            ("starts", t.started as u64),
            ("cancels", t.canceled as u64),
            ("ends", t.ended as u64),
            ("running", tasks::running() as u64),
            ("blocks", c.blocks),
        ];
        Counted { values, holes: engine::hole_counts() }
    }

    fn get(&self, k: &str) -> u64 {
        self.values.iter().find(|(n, _)| *n == k).map_or(0, |(_, v)| *v)
    }

    fn hole(&self, k: &str) -> u64 {
        self.holes.iter().find(|(n, _)| n == k).map_or(0, |(_, v)| *v)
    }
}

/// Whether a step line starts the window of the next checkpoint (`Step.is_action`): every
/// step but a check (`expect-...`, `until`, `host expect ...`), a mark (`mark-node`, `mark`,
/// `delta`), a report (`labels`, `screenshot`, `dump`) and a staged answer.
fn acts(w: &[String]) -> bool {
    let cmd = w[0].as_str();
    let check = cmd.starts_with("expect-") || cmd == "until" || (cmd == "host" && w.get(1).map(String::as_str) == Some("expect"));
    !check && !matches!(cmd, "mark-node" | "mark" | "delta" | "labels" | "screenshot" | "dump" | "stub-http" | "stub-http-reject" | "answer-port")
}

/// The `:NAME` options of a step line after its positional words, in any order, each at most
/// once: a name in `valued` takes the next word as its value, a name in `flags` stands alone
/// (`press`'s `:code "CODE"`, `:composing`, `:altgraph`; row KE0). For any step with options.
struct Opts(Vec<(String, Option<String>)>);

impl Opts {
    fn parse(words: &[String], valued: &[&str], flags: &[&str]) -> Result<Opts, String> {
        let mut out: Vec<(String, Option<String>)> = Vec::new();
        let mut it = words.iter();
        while let Some(name) = it.next() {
            if out.iter().any(|(n, _)| n == name) {
                return Err(format!("{name} is given twice"));
            }
            if valued.contains(&name.as_str()) {
                let v = it.next().filter(|v| !v.starts_with(':')).ok_or_else(|| format!("{name} needs a value"))?;
                out.push((name.clone(), Some(v.clone())));
            } else if flags.contains(&name.as_str()) {
                out.push((name.clone(), None));
            } else {
                return Err(format!("unknown option {name}"));
            }
        }
        Ok(Opts(out))
    }

    /// The value of a valued option that was given.
    fn value(&self, name: &str) -> Option<&str> {
        self.0.iter().find(|(n, _)| n == name).and_then(|(_, v)| v.as_deref())
    }

    /// A flag option was given.
    fn flag(&self, name: &str) -> bool {
        self.0.iter().any(|(n, _)| n == name)
    }
}

/// The pointer options of a step (`Step.Ptr`, row EV4; `Emit.ptr` writes only those that are
/// not the default): the button, the modifiers, the kind (a finger is `Finger(id)`, by default
/// 3; a pen's id is `pointer::set_pen_id`), the pressure, the click count, the id, the zoom.
struct Ptr {
    button: MouseEventButton,
    mods: Modifiers,
    kind: u8,
    pressure: Option<f64>,
    clicks: u64,
    id: u64,
    zoom: bool,
}

impl Ptr {
    fn parse(words: &[String]) -> Result<Ptr, String> {
        let o = Opts::parse(words, &[":button", ":mods", ":kind", ":pressure", ":clicks", ":id"], &[":zoom"])?;
        let button = match o.value(":button").unwrap_or("primary") {
            "primary" => MouseEventButton::Main,
            "middle" => MouseEventButton::Auxiliary,
            "secondary" => MouseEventButton::Secondary,
            "back" => MouseEventButton::Fourth,
            "forward" => MouseEventButton::Fifth,
            b => return Err(format!("not a button: {b}")),
        };
        let mut mods = Modifiers::empty();
        for m in o.value(":mods").unwrap_or("").split('+').filter(|m| !m.is_empty()) {
            mods |= match m {
                "Primary" => primary(),
                "Control" => Modifiers::CONTROL,
                "Shift" => Modifiers::SHIFT,
                "Alt" => Modifiers::ALT,
                "Meta" => Modifiers::META,
                _ => return Err(format!("not a modifier: {m}")),
            };
        }
        let kind = match o.value(":kind").unwrap_or("mouse") {
            "mouse" => 0,
            "pen" => 1,
            "touch" => 2,
            k => return Err(format!("not a pointer kind: {k}")),
        };
        let num = |n: &str| o.value(n).map(|v| v.parse::<u64>().map_err(|_| format!("{n}: not a number: {v}"))).transpose();
        let pressure = o.value(":pressure").map(|v| v.parse::<f64>().map_err(|_| format!(":pressure: not a number: {v}"))).transpose()?;
        Ok(Ptr { button, mods, kind, pressure, clicks: num(":clicks")?.unwrap_or(0), id: num(":id")?.unwrap_or(0), zoom: o.flag(":zoom") })
    }

    /// The event at the client point (`x`, `y`); `down`: the button is held.
    fn event(&self, x: f32, y: f32, down: bool) -> BlitzPointerEvent {
        let bv = b();
        let held = if down { MouseEventButtons::from(self.button) } else { MouseEventButtons::empty() };
        let mut e = pointer(bv, x, y, held);
        e.button = self.button;
        e.mods = self.mods;
        crate::pointer::set_pen_id(if self.kind == 1 { self.id } else { 0 });
        e.id = match self.kind {
            1 => BlitzPointerId::Pen,
            2 => BlitzPointerId::Finger(if self.id == 0 { 3 } else { self.id }),
            _ => BlitzPointerId::Mouse,
        };
        if self.kind != 0 {
            e.details.pressure = self.pressure.unwrap_or(if down { 0.5 } else { 0.0 });
        }
        e
    }
}

/// A quoted string token (`Emit.quote`).
fn quote(s: &str) -> String {
    let e = s.replace('\\', "\\\\").replace('"', "\\\"").replace('\n', "\\n").replace('\t', "\\t").replace('\r', "\\r");
    format!("\"{e}\"")
}

/// The `react` lines of checkpoint `name` over the window from `base` to `now` (`React.lines`):
/// one per kind not skipped, `law`, `check` (or its refusal), the hole buckets with calls, and
/// `mode at-most KIND...` with `:at-most`.
fn react_lines(name: &str, at_most: &[String], skip: &[String], base: &Counted, now: &Counted, law: bool, check: Result<bool, &str>) -> Vec<String> {
    let head = format!("react {}", quote(name));
    let skipped = |k: &str| skip.iter().any(|s| s == k);
    let ok = |b: bool| if b { "ok" } else { "broken" };
    let mut out = Vec::new();
    for (k, gauge) in REACT_KINDS {
        if k == "holes" || skipped(k) {
            continue;
        }
        let n = if gauge { now.get(k) } else { now.get(k).saturating_sub(base.get(k)) };
        out.push(format!("{head} {k} {n}"));
    }
    out.push(format!("{head} law {}", ok(law)));
    match check {
        Ok(b) => out.push(format!("{head} check {}", ok(b))),
        Err(why) => out.push(format!("{head} refused check # {why}")),
    }
    if !skipped("holes") {
        for (k, v) in &now.holes {
            let n = v.saturating_sub(base.hole(k));
            if n > 0 {
                out.push(format!("{head} hole {k} {n}"));
            }
        }
    }
    if !at_most.is_empty() {
        out.push(format!("{head} mode at-most {}", at_most.join(" ")));
    }
    out
}

/// The name, `:at-most` kinds and `:skip` kinds of an `expect-react` line (`Emit.step`).
fn react_args(w: &[String]) -> Result<(String, Vec<String>, Vec<String>), String> {
    let name = w.get(1).cloned().ok_or("usage: expect-react \"NAME\" [:at-most KIND...] [:skip KIND...]")?;
    let (mut at_most, mut skip) = (Vec::new(), Vec::new());
    let mut into_skip = None;
    for t in &w[2..] {
        match t.as_str() {
            ":at-most" => into_skip = Some(false),
            ":skip" => into_skip = Some(true),
            k => match into_skip {
                Some(true) => skip.push(k.to_string()),
                Some(false) => at_most.push(k.to_string()),
                None => return Err(format!("expect-react: {k} before :at-most or :skip")),
            },
        }
    }
    Ok((name, at_most, skip))
}

impl Spec {
    /// `advance MS` for the `every` subscriptions: each ticks at the multiples of its period
    /// up to the new time, in time order (ties in subscription order), with the virtual time
    /// as its data; one a tick mounts starts at the next multiple after it. At most 100,000
    /// ticks. In a simulation the tasks' clock moves to each tick's time first, so what a tick
    /// starts (`ctx.after!`) counts from that time; returns the ms it still has to move.
    fn tick_every(&mut self, ms: u64) -> u64 {
        let target = self.vnow + ms;
        let sim = tasks::mode() == tasks::Mode::Sim;
        let mut moved = self.vnow;
        for _ in 0..100_000 {
            view::flush();
            let live: Vec<((u64, u32), u64)> = view::v().every.iter().map(|(&k, t)| (k, (t.0.as_millis() as u64).max(1))).collect();
            self.every_next.retain(|k, _| live.iter().any(|(l, _)| l == k));
            for &(k, p) in &live {
                let now = self.vnow;
                self.every_next.entry(k).or_insert((now / p + 1) * p);
            }
            let next = self.every_next.iter().filter(|&(_, &t)| t <= target).map(|(&k, &t)| (t, k)).min();
            let Some((t, k)) = next else { break };
            let p = live.iter().find(|(l, _)| *l == k).map_or(1, |x| x.1);
            if sim && t > moved {
                tasks::command(&["advance".to_string(), (t - moved).to_string()]);
                tasks::after_event();
                moved = t;
            }
            self.vnow = t;
            self.every_next.insert(k, t + p);
            ui::run(0, vec![Pending::Fire { kind: "every".into(), block: k.0, sub: k.1, data: t.to_string() }], &mut self.r.log);
        }
        self.vnow = target;
        target - moved
    }

    /// `reload` (BOINK_SPECS 6.13; an in-process restart, as the macOS and native runners):
    /// the tasks end, the engine is torn down and started again with the same flags in the
    /// same document and window, the picked files go (their ids go on), the store, the saves
    /// and the clocks stay. The checkpoint window starts at the new mount (the native rule).
    /// The router's events a step made go to the app (`ui::run` delivers them).
    fn deliver_nav(&mut self) {
        ui::run(cur(), vec![Pending::Nav], &mut self.r.log);
        self.r.settle();
    }

    fn reload(&mut self) -> Result<(), String> {
        crate::store::drop_handles();
        if crate::store::mutant("reload-keeps-engine") {
            return Ok(());
        }
        if !tasks::reset() {
            return Err("tasks still running after the reload's cancel".into());
        }
        engine::unmount();
        view::flush();
        engine::deinit();
        self.every_next.clear();
        self.base = Counted::now();
        engine::start(&self.flags);
        self.r.settle();
        Ok(())
    }

    /// The elements (window, node) of window `k` under `n` in document order, with `keep`.
    fn walk(k: usize, n: NodeId, keep: &mut dyn FnMut(&BlitzView, NodeId) -> bool, out: &mut Vec<(usize, NodeId)>) {
        let Some(v) = ui::win(k) else { return };
        let Some(node) = v.doc.get_node(n) else { return };
        if let Some(e) = node.element_data() {
            if matches!(&*e.name.local, "head" | "script" | "style" | "template") {
                return;
            }
            if keep(v, n) {
                out.push((k, n));
            }
        }
        let children: Vec<NodeId> = node.children.iter().copied().collect();
        for c in children {
            Self::walk(k, c, keep, out);
        }
    }

    fn all_with(keep: &mut dyn FnMut(&BlitzView, NodeId) -> bool) -> Vec<(usize, NodeId)> {
        view::flush();
        let mut out = Vec::new();
        for k in ui::all().open() {
            let Some(v) = ui::win(k) else { continue };
            let root = v.doc.root_node().id;
            Self::walk(k, root, keep, &mut out);
        }
        out
    }

    /// Whether `n` has a non-empty box. An element in a `display: none` subtree has none:
    /// Blitz keeps its last layout, so its rect is the one it had when it was shown (a closed
    /// dialog's content, DF6).
    fn has_box(v: &mut BlitzView, n: NodeId) -> bool {
        v.resolve();
        let mut at = v.doc.get_node(n);
        while let Some(node) = at {
            if node.primary_styles().is_some_and(|s| s.get_box().display.is_none()) {
                return false;
            }
            at = node.parent.and_then(|p| v.doc.get_node(p));
        }
        v.doc.get_client_bounding_rect(n).is_some_and(|r| r.width > 0.0 && r.height > 0.0)
    }

    /// Every element the locator kind finds (`@n` not applied).
    fn find(by: &By) -> Result<Vec<(usize, NodeId)>, String> {
        match by {
            By::Css(sel) => {
                view::flush();
                ui::all().query_all(sel)
            }
            By::TestId(id) => Ok(Self::all_with(&mut |v, n| v.attr(n, "data-testid").as_deref() == Some(id.as_str()))),
            By::Text(t) => {
                let want = normalize(t);
                let hits = Self::all_with(&mut |v, n| normalize(&v.text_content(n)) == want);
                // The deepest: an element is left out when one inside it matches too.
                let inside = |(k, a): (usize, NodeId), (k2, h): (usize, NodeId)| {
                    let Some(v) = ui::win(k) else { return false };
                    let mut at = v.doc.get_node(h).and_then(|x| x.parent);
                    while let Some(p) = at {
                        if p == a {
                            return k == k2;
                        }
                        at = v.doc.get_node(p).and_then(|x| x.parent);
                    }
                    false
                };
                Ok(hits.iter().copied().filter(|&h| !hits.iter().any(|&x| x != h && inside(h, x))).collect())
            }
            By::Label(t) => {
                let want = normalize(t);
                let names = Self::names();
                Ok(Self::all_with(&mut |v, n| {
                    if v.attr(n, "aria-label").is_some_and(|l| normalize(&l) == want) {
                        return true;
                    }
                    let field = matches!(v.tag(n).as_deref(), Some("input" | "textarea" | "select"));
                    field && names.get(&n.as_u64()).is_some_and(|(_, name)| *name == want)
                }))
            }
            By::Role(role, name) => {
                let want = normalize(name);
                let names = Self::names();
                let found = Self::all_with(&mut |_, n| names.get(&n.as_u64()).is_some_and(|(r, nm)| r == role && *nm == want));
                // A role locator finds what is shown (the native runner's `Dom.visible`).
                Ok(found.into_iter().filter(|&(k, n)| ui::win(k).is_some_and(|v| Self::has_box(v, n))).collect())
            }
        }
    }

    /// The ARIA role and accessible name of each node of every open window, from the
    /// AccessKit tree Blitz builds (`a11y::tree`). Node ids of different windows may
    /// coincide; the main window's come last, so they win (a spec seldom has two).
    fn names() -> HashMap<u64, (String, String)> {
        view::flush();
        let mut out = HashMap::new();
        let mut open = ui::all().open();
        open.reverse();
        for k in open {
            let Some(v) = ui::win(k) else { continue };
            v.resolve();
            let tree = crate::a11y::tree(v);
            for (id, node) in tree.nodes.iter() {
                if let Some(r) = aria_name(node.role()) {
                    out.insert(id.0, (r.to_string(), normalize(node.label().unwrap_or(""))));
                }
            }
        }
        out
    }

    /// `host surface-center CANVAS WIDTH HEIGHT RRGGBBAA`: the size of the GPU surface of the
    /// canvas and the color of its center pixel.
    fn surface_center(&mut self, canvas: &str, size: (u64, u64), color: &str) -> Result<(), String> {
        let n = self.resolve(&Loc { by: By::Css(canvas.into()), nth: None })?;
        let name = ui::blitz().attr(n, "data-gpu").ok_or("the element has no data-gpu")?;
        let (w, h, pixels) = crate::gpu_compute::read_surface(&name)?;
        let at = ((h / 2 * w + w / 2) * 4) as usize;
        let got: String = pixels[at..at + 4].iter().map(|b| format!("{b:02x}")).collect();
        if (u64::from(w), u64::from(h), got.as_str()) != (size.0, size.1, color) {
            return Err(format!("the surface is {w}x{h} with {got} at its center, not {}x{} with {color}", size.0, size.1));
        }
        Ok(())
    }

    /// `host surface-png CANVAS PATH`: the pixels of the GPU surface of the canvas as a PNG
    /// file. `screenshot` paints on the CPU, which leaves a GPU canvas empty.
    fn surface_png(&mut self, canvas: &str, path: &str) -> Result<(), String> {
        let n = self.resolve(&Loc { by: By::Css(canvas.into()), nth: None })?;
        let name = ui::blitz().attr(n, "data-gpu").ok_or("the element has no data-gpu")?;
        let (w, h, pixels) = crate::gpu_compute::read_surface(&name)?;
        ui::write_png(path, &pixels, w, h)?;
        eprintln!("[host] surface {name}: {path} ({w}x{h})");
        Ok(())
    }

    /// The one element a locator names (the native runner's `Dom.resolve`); its window
    /// becomes the current one.
    /// `host surface CANVAS SHOT PERCENT` (CSS selectors): the pixels of the GPU surface of the
    /// canvas against the program `$BOINK_SPEC_TWIN` run with the words of the text of SHOT,
    /// which writes RGBA as hex; at least PERCENT of the pixels equal (each channel within 2).
    fn surface(&mut self, canvas: &str, shot: &str, share: &str) -> Result<(), String> {
        let n = self.resolve(&Loc { by: By::Css(canvas.into()), nth: None })?;
        let name = ui::blitz().attr(n, "data-gpu").ok_or("the element has no data-gpu")?;
        let n = self.resolve(&Loc { by: By::Css(shot.into()), nth: None })?;
        let args = normalize(&ui::blitz().text_content(n));
        let min: f64 = share.parse().map_err(|_| format!("not a number: {share}"))?;
        let twin = std::env::var_os("BOINK_SPEC_TWIN").ok_or("BOINK_SPEC_TWIN names no twin program")?;
        let (w, h, got) = crate::gpu_compute::read_surface(&name)?;
        let size = format!("{w} {h} ");
        if !args.starts_with(&size) {
            return Err(format!("the surface is {w}x{h}, the shot is {args:?}"));
        }
        let out = std::process::Command::new(twin).args(args.split(' ')).output().map_err(|e| format!("the twin did not run: {e}"))?;
        let hex = String::from_utf8_lossy(&out.stdout);
        let want: Vec<u8> = hex.trim().as_bytes().chunks(2).filter_map(|c| u8::from_str_radix(std::str::from_utf8(c).ok()?, 16).ok()).collect();
        if !out.status.success() || want.len() != got.len() {
            return Err(format!("the twin gave {} bytes, not {}: {}", want.len(), got.len(), String::from_utf8_lossy(&out.stderr)));
        }
        let same = got.chunks(4).zip(want.chunks(4)).filter(|(a, b)| a.iter().zip(b.iter()).all(|(x, y)| x.abs_diff(*y) <= 2)).count();
        let percent = same as f64 * 100.0 / f64::from(w * h);
        eprintln!("[host] surface {name}: {percent:.2}% of {w}x{h} pixels equal the CPU twin (at least {min}%)");
        if percent < min {
            return Err(format!("{percent:.2}% of the pixels equal the CPU twin, at least {min}%"));
        }
        Ok(())
    }

    /// A wheel turn over the point at (FX, FY), fractions of the box of the CSS selector.
    fn wheel_in_box(&mut self, css: &str, fx: f32, fy: f32, dy: f64) -> Result<(), String> {
        let n = self.resolve(&Loc { by: By::Css(css.into()), nth: None })?;
        let bv = b();
        bv.resolve();
        let r = bv.doc.get_client_bounding_rect(n).ok_or("the element has no box")?;
        self.wheel_at(r.x as f32 + fx * r.width as f32, r.y as f32 + fy * r.height as f32, dy, Modifiers::empty());
        Ok(())
    }

    fn resolve(&mut self, l: &Loc) -> Result<NodeId, String> {
        let found = Self::find(&l.by)?;
        let (k, n) = match l.nth {
            Some(i) => *found.get(i).ok_or_else(|| format!("no match {i} (zero-based): {} element(s) match", found.len()))?,
            None => match found.as_slice() {
                [one] => *one,
                [] => return Err("no element matches".into()),
                _ => return Err(format!("{} elements match; add :nth K", found.len())),
            },
        };
        set_cur(k);
        Ok(n)
    }

    /// An element an action can use: found, shown and enabled.
    fn actionable(&mut self, l: &Loc) -> Result<NodeId, String> {
        let n = self.resolve(l)?;
        if !Self::has_box(b(), n) {
            return Err("the element is not visible".into());
        }
        if disabled(n) {
            return Err("the element is disabled".into());
        }
        Ok(n)
    }

    /// `Run::centre`: the centre of `n`, after checking that a pointer there hits it.
    fn centre(&mut self, n: NodeId) -> Result<(f32, f32), String> {
        let what = describe(b(), n);
        let f0 = self.r.failures;
        let at = self.r.centre(&what, n);
        self.taken(f0)?;
        at.ok_or_else(|| format!("{what} cannot be clicked"))
    }

    /// The `FAIL` lines the harness wrote since `f0` failures, as one reason.
    fn taken(&mut self, f0: usize) -> Result<(), String> {
        if self.r.failures == f0 {
            return Ok(());
        }
        let msgs: Vec<String> = self.r.out.lines().filter_map(|l| l.strip_prefix("FAIL ").map(str::to_string)).collect();
        self.r.failures = f0;
        Err(normalize(&msgs.join("; ")))
    }

    fn set_check(&mut self, l: &Loc, want: bool) -> Result<(), String> {
        let n = self.actionable(l)?;
        let checked = |n| b().get(n).element_data().and_then(|e| e.checkbox_input_checked());
        let Some(now) = checked(n) else { return Err(format!("{} is not a checkbox or radio button", describe(b(), n))) };
        if now == want {
            return Ok(());
        }
        if !want && b().attr(n, "type").as_deref() == Some("radio") {
            return Err("a radio button cannot be unchecked".into());
        }
        let (x, y) = self.centre(n)?;
        self.r.click_at(x, y);
        if checked(n) != Some(want) {
            return Err("the click did not change the checked state".into());
        }
        Ok(())
    }

    /// Move the focus to `n` (focus and blur events, no click: Playwright's `locator.focus`,
    /// the native runner's `move_focus`), as an assistive technology's Focus action does.
    fn focus(&mut self, n: NodeId) -> Result<(), String> {
        if focused() != Some(n) {
            let k = cur();
            let pending = ui::focus_node(k, n);
            ui::run(k, pending, &mut self.r.log);
            self.r.settle();
        }
        if focused() != Some(n) {
            return Err(format!("{} did not take the focus", describe(b(), n)));
        }
        Ok(())
    }

    /// A wheel event over the point (x, y), as the harness's `wheel` (DY > 0 scrolls down).
    fn wheel_at(&mut self, x: f32, y: f32, dy: f64, mods: Modifiers) {
        let bv = b();
        let ev = BlitzWheelEvent {
            // winit's sign: a positive delta moves the content down (scrolls up).
            delta: BlitzWheelDelta::Pixels(0.0, -dy),
            phase: Default::default(),
            source: Default::default(),
            coords: coords(bv, x, y),
            buttons: MouseEventButtons::empty(),
            mods,
            element: Default::default(),
        };
        self.r.send(vec![UiEvent::PointerMove(pointer(bv, x, y, MouseEventButtons::empty())), UiEvent::Wheel(ev)]);
    }

    /// `until MS CHECK`: the check again and again, the real loop running in between, until
    /// it holds or MS ms of wall time went (the harness's `until`: the animation clock moves
    /// with the loop's time, in frames of 16 ms while a `frame` subscription is mounted).
    fn until(&mut self, ms: u64, check: &Tokens) -> Result<(), String> {
        let start = Instant::now();
        let until = start + Duration::from_millis(ms);
        let mut moved = 0.0;
        let mut stepped = 0u64;
        let result = loop {
            self.r.out.clear();
            let why = match self.step(check) {
                Ok(()) => break Ok(()),
                Err(why) => why,
            };
            self.r.out.clear();
            if ui::frames_mounted() {
                if stepped + 16 > ms {
                    break Err(format!("after {ms} ms: {why}"));
                }
                self.r.resolve_all();
                crate::anim::advance(16.0);
                self.r.frame();
                self.r.resolve_all();
                ui::run_queued_events(&mut self.r.log);
                ui::run_leaves(&mut self.r.log);
                stepped += 16;
                continue;
            }
            let more = self.r.pump(until);
            let to = (start.elapsed().as_secs_f64() * 1000.0).min(ms as f64);
            if to > moved {
                self.r.resolve_all();
                crate::anim::advance(to - moved);
                self.r.resolve_all();
                ui::run_queued_events(&mut self.r.log);
                ui::run_leaves(&mut self.r.log);
                moved = to;
            }
            if !more {
                break self.step(check).map_err(|why| format!("after {ms} ms: {why}"));
            }
        };
        self.r.settle();
        result
    }

    /// A harness verb, as an old script line would give it.
    fn verb(&mut self, w: Vec<String>, t: &Tokens) {
        self.r.step(&Tokens { w, nth: t.nth, given: t.given });
    }

    fn step(&mut self, t: &Tokens) -> Result<(), String> {
        let w = &t.w;
        let cmd = w[0].as_str();
        let nth = t.given.then_some(t.nth);
        let num = |s: &str| s.parse::<u64>().map_err(|_| format!("not a number: {s}"));
        let host_check = cmd == "host" && w.get(1).map(String::as_str) == Some("expect");
        if !cmd.starts_with("expect-") && cmd != "mark" && cmd != "labels" && !host_check {
            self.ops0 = view::v().applied;
        }
        // The locator of a step that has one first, and the words after it.
        let loc = |i: usize| -> Result<(Loc, &[String]), String> {
            let kind = w.get(i).ok_or_else(|| format!("{cmd} needs a locator"))?;
            let arg = |j: usize| w.get(j).cloned().ok_or_else(|| format!("{cmd}: the locator {kind} needs a value"));
            let (by, next) = match kind.as_str() {
                "role" => (By::Role(arg(i + 1)?, arg(i + 2)?), i + 3),
                "label" => (By::Label(arg(i + 1)?), i + 2),
                "text" => (By::Text(arg(i + 1)?), i + 2),
                "test-id" => (By::TestId(arg(i + 1)?), i + 2),
                "css" => (By::Css(arg(i + 1)?), i + 2),
                k => return Err(format!("unknown locator kind {k}")),
            };
            Ok((Loc { by, nth }, &w[next.min(w.len())..]))
        };
        let f0 = self.r.failures;
        match cmd {
            // The pointer steps (EV3) with their options (`Ptr`): a click is a move onto the element
            // (no hover for a finger), a press and its up, `:clicks N` times (Blitz counts them, as
            // a browser); `context-click` is a click of the secondary button.
            "click" | "context-click" => {
                let (l, rest) = loc(1)?;
                let mut o = Ptr::parse(rest)?;
                if cmd == "context-click" {
                    o.button = MouseEventButton::Secondary;
                }
                let n = self.actionable(&l)?;
                let (x, y) = self.centre(n)?;
                crate::pointer::reset_clicks();
                let mut evs = Vec::new();
                if o.kind != 2 {
                    evs.push(UiEvent::PointerMove(o.event(x, y, false)));
                }
                for _ in 0..o.clicks.max(1) {
                    evs.push(UiEvent::PointerDown(o.event(x, y, true)));
                    evs.push(UiEvent::PointerUp(o.event(x, y, false)));
                }
                self.r.send(evs);
            }
            "pointer-down" | "pointer-up" | "pointer-cancel" => {
                let (l, rest) = loc(1)?;
                let o = Ptr::parse(rest)?;
                let n = self.resolve(&l)?;
                let (x, y) = self.centre(n)?;
                let ev = match cmd {
                    "pointer-down" => UiEvent::PointerDown(o.event(x, y, true)),
                    "pointer-up" => UiEvent::PointerUp(o.event(x, y, false)),
                    _ => UiEvent::PointerCancel(o.event(x, y, false)),
                };
                self.r.send(vec![ev]);
            }
            // A finger held MS ms (default 500) at the element: the long press is checked at that
            // time (`ui::long_presses`), then the finger goes up (a shorter hold is a tap).
            "long-press" => {
                let (l, rest) = loc(1)?;
                let o = Opts::parse(rest, &[":ms"], &[])?;
                let ms = num(o.value(":ms").unwrap_or("500"))?;
                let n = self.actionable(&l)?;
                let (x, y) = self.centre(n)?;
                let finger = Ptr { button: MouseEventButton::Main, mods: Modifiers::empty(), kind: 2, pressure: None, clicks: 0, id: 0, zoom: false };
                crate::pointer::reset_clicks();
                self.r.send(vec![UiEvent::PointerDown(finger.event(x, y, true))]);
                for (k, p) in ui::long_presses(Instant::now() + Duration::from_millis(ms)) {
                    ui::run(k, p, &mut self.r.log);
                }
                self.r.settle();
                self.r.send(vec![UiEvent::PointerUp(finger.event(x, y, false))]);
            }
            "fill" => {
                let (l, rest) = loc(1)?;
                let [text] = rest else { return Err("usage: fill LOC \"text\"".into()) };
                let n = self.actionable(&l)?;
                if b().get(n).element_data().and_then(|e| e.text_input_data()).is_none() {
                    return Err(format!("fill needs a text field, got {}", describe(b(), n)));
                }
                if b().attr(n, "readonly").is_some() {
                    return Err("the field is read-only".into());
                }
                self.focus(n)?;
                // The field's text goes first (select all, then delete), then each character.
                if !crate::router::value_of(b().base(), n).is_empty() {
                    let (k, c, m) = parse_key("ctrl+a").unwrap();
                    self.r.key(k, c, m);
                    let (k, c, m) = parse_key("Backspace").unwrap();
                    self.r.key(k, c, m);
                }
                for ch in text.chars() {
                    let s = ch.to_string();
                    let (key, code, _) = parse_key(&s).unwrap_or((Key::Character(s.clone()), Code::Unidentified, Modifiers::empty()));
                    self.r.key(key, code, Modifiers::empty());
                }
            }
            "check" | "uncheck" => {
                let (l, _) = loc(1)?;
                self.set_check(&l, cmd == "check")?;
            }
            // `select-option LOC "VALUE"` (DF1): through the window's own list, as a user: a click
            // on the box opens it, a click on the row whose option has the value VALUE (else the
            // label) chooses it. Two clicks at most; the step fails when the list does not open,
            // has no such row, or is still open after the second click.
            "select-option" => {
                let (l, rest) = loc(1)?;
                let [want] = rest else { return Err("usage: select-option LOC \"value\"".into()) };
                let n = self.actionable(&l)?;
                if b().tag(n).as_deref() != Some("select") {
                    return Err(format!("select-option needs a select, got {}", describe(b(), n)));
                }
                let k = cur();
                if !crate::select::is_open(k) {
                    let (x, y) = self.centre(n)?;
                    self.r.click_at(x, y);
                }
                let row = crate::select::row_to_click(k, want)?;
                let (x, y) = self.centre(row)?;
                self.r.click_at(x, y);
                if crate::select::is_open(k) {
                    return Err("the select's list did not close".into());
                }
            }
            // `dispatch LOC EVENT "DATA"` (SP4e): the element's own handler for EVENT runs with
            // DATA, with no input through Blitz (the old task scripts' `fire` and `type` of the
            // text-DOM driver; the DVUI driver's too, so their task traces agree).
            "dispatch" => {
                let (l, rest) = loc(1)?;
                let [event, data] = rest else { return Err("usage: dispatch LOC EVENT \"data\"".into()) };
                let n = self.actionable(&l)?;
                let found = b().listeners.get(&n).and_then(|ls| ls.iter().find(|(e, ..)| e == event)).map(|&(_, block, handler, _)| (block, handler));
                let Some((block, handler)) = found else { return Err(format!("no {event} handler on the element")) };
                let k = cur();
                ui::run(k, vec![Pending::Dispatch { event: event.clone(), block, handler, data: data.clone(), answers: None, at: None }], &mut self.r.log);
                self.r.settle();
            }
            // `press LOC|focused "CHORD" [:code "CODE"] [:composing] [:altgraph]` (row KE0): the key
            // text as written, `:code` the physical key, `is_composing` and `ALT_GRAPH`.
            "press" => {
                let (chord, more) = if w.get(1).map(String::as_str) == Some("focused") {
                    (w.get(2).cloned(), w.get(3..).unwrap_or_default())
                } else {
                    let (l, rest) = loc(1)?;
                    let n = self.actionable(&l)?;
                    self.focus(n)?;
                    (rest.first().cloned(), rest.get(1..).unwrap_or_default())
                };
                let chord = chord.ok_or("usage: press LOC|focused \"KEY\" [:code \"CODE\"] [:composing] [:altgraph]")?;
                let opts = Opts::parse(more, &[":code"], &[":composing", ":altgraph"])?;
                let (key, mut code, mut mods) = parse_key(&chord).ok_or_else(|| format!("not a key: {chord}"))?;
                if let Some(c) = opts.value(":code") {
                    code = Code::from_str(c).map_err(|_| format!("not a key code: {c}"))?;
                }
                if opts.flag(":altgraph") {
                    mods |= Modifiers::ALT_GRAPH;
                }
                self.r.key_of(key, code, mods, opts.flag(":composing"));
            }
            "focus" => {
                let (l, _) = loc(1)?;
                let n = self.resolve(&l)?;
                // An element that cannot take the focus keeps it where it was (as natively).
                let _ = self.focus(n);
            }
            "blur" => {
                let (l, _) = loc(1)?;
                let n = self.resolve(&l)?;
                // Only the element that has the focus loses it; else a no-op (as natively).
                let k = cur();
                let pending = ui::blur_node(k, n);
                ui::run(k, pending, &mut self.r.log);
                self.r.settle();
            }
            "pointer-move" => {
                let (l, rest) = loc(1)?;
                let o = Ptr::parse(rest)?;
                let n = self.actionable(&l)?;
                let (x, y) = self.centre(n)?;
                let mut e = o.event(x, y, false);
                // A pointer that is down moves with its button held.
                if crate::pointer::down_node(crate::pointer::pointer_id(&e)).is_some() {
                    e.buttons = MouseEventButtons::from(o.button);
                }
                self.r.send(vec![UiEvent::PointerMove(e)]);
            }
            "expect-text" | "expect-value" => {
                let (l, rest) = loc(1)?;
                let [want] = rest else { return Err(format!("usage: {cmd} LOC \"text\"")) };
                let n = self.resolve(&l)?;
                if cmd == "expect-text" {
                    let got = normalize(&b().text_content(n));
                    if got != normalize(want) {
                        return Err(format!("got {got:?}"));
                    }
                } else {
                    // A file input's value is its files' (HTML 4.10.5.4, the "filename" mode).
                    let got = if crate::router::is_file_input(b().base(), n) { b().file_value(n) } else { crate::router::value_of(b().base(), n) };
                    if got != *want {
                        return Err(format!("got {got:?}"));
                    }
                }
            }
            "expect-visible" => {
                let (l, _) = loc(1)?;
                let n = self.resolve(&l)?;
                if !Self::has_box(b(), n) {
                    return Err("the element is hidden".into());
                }
            }
            "expect-absent" => {
                let (l, _) = loc(1)?;
                let found = Self::find(&l.by)?;
                let picked: Vec<(usize, NodeId)> = match l.nth {
                    Some(i) => found.get(i).copied().into_iter().collect(),
                    None => found,
                };
                let shown = picked.into_iter().filter(|&(k, n)| ui::win(k).is_some_and(|v| Self::has_box(v, n))).count();
                if shown > 0 {
                    return Err(format!("{shown} visible element(s) match"));
                }
            }
            "expect-attr" | "expect-no-attr" => {
                let (l, rest) = loc(1)?;
                let n = self.resolve(&l)?;
                let name = rest.first().ok_or_else(|| format!("usage: {cmd} LOC NAME ..."))?;
                let got = b().attr(n, name);
                match (cmd, got, rest.get(1)) {
                    ("expect-attr", Some(v), Some(want)) if v == *want => {}
                    ("expect-attr", Some(v), Some(_)) => return Err(format!("{name} is {v:?}")),
                    ("expect-attr", None, Some(_)) => return Err(format!("no attribute {name}")),
                    ("expect-no-attr", Some(v), None) => return Err(format!("{name} is {v:?}")),
                    ("expect-no-attr", None, None) => {}
                    _ => return Err(format!("usage: {cmd} LOC NAME ...")),
                }
            }
            "expect-checked" | "expect-disabled" => {
                let (l, rest) = loc(1)?;
                let want = match rest {
                    [v] if v == "true" => true,
                    [v] if v == "false" => false,
                    _ => return Err(format!("usage: {cmd} LOC true|false")),
                };
                let n = self.resolve(&l)?;
                if cmd == "expect-checked" {
                    let got = b().get(n).element_data().and_then(|e| e.checkbox_input_checked()).unwrap_or_else(|| b().attr(n, "aria-checked").as_deref() == Some("true"));
                    if got != want {
                        return Err((if got { "it is checked" } else { "it is not checked" }).into());
                    }
                } else {
                    let got = disabled(n);
                    if got != want {
                        return Err((if got { "it is disabled" } else { "it is enabled" }).into());
                    }
                }
            }
            "expect-focused" => {
                let (l, _) = loc(1)?;
                let n = self.resolve(&l)?;
                if focused() != Some(n) {
                    return Err("it does not have the focus".into());
                }
            }
            "expect-count" => {
                let (l, rest) = loc(1)?;
                let [want] = rest else { return Err("usage: expect-count LOC N".into()) };
                let got = Self::find(&l.by)?.len() as u64;
                if got != num(want)? {
                    return Err(format!("{got} element(s) match"));
                }
            }
            "expect-law" => {
                if let Some((got, want)) = view::law() {
                    return Err(format!("the live DOM {got:?} is not the render {want:?}"));
                }
            }
            // A checkpoint (RT1b, docs/BOINK_SPECS.md 17): the render law and the debug check,
            // whose failure fails it, and the `react` lines of the window since the last action
            // step (the run loop reads `base` before each).
            "expect-react" => {
                let (name, at_most, skip) = react_args(w)?;
                let now = Counted::now();
                let law = view::law();
                let mut reports = if self.check { engine::check_report() } else { Vec::new() };
                reports.extend(ui::all().take_reports());
                let check = if self.check { Ok(reports.is_empty()) } else { Err("the run has no --boink-check") };
                self.said = react_lines(&name, &at_most, &skip, &self.base, &now, law.is_none(), check);
                if !reports.is_empty() {
                    return Err(format!("check: {}", normalize(&reports.join("; "))));
                }
                if let Some((got, want)) = law {
                    return Err(format!("the live DOM {got:?} is not the render {want:?}"));
                }
            }
            "expect-calls" | "expect-writes" | "expect-blocks" | "expect-subs" => {
                let [_, want] = w.as_slice() else { return Err(format!("usage: {cmd} N")) };
                view::flush();
                let got = match cmd {
                    "expect-calls" => engine::stats().last_calls,
                    "expect-writes" => (view::v().applied - self.ops0) as u64,
                    "expect-blocks" => engine::live_blocks() as u64,
                    _ => view::v().dom.subs.len() as u64,
                };
                if got != num(want)? {
                    return Err(format!("got {got}"));
                }
                // RT1a: the engine's reactivity counters agree with the host's running total
                // of hole calls (`boink_engine_stats`, summed per update).
                if cmd == "expect-calls" && engine::counts().calls != engine::stats().calls {
                    return Err(format!("rt1a: the engine counted {} hole calls, the host {}", engine::counts().calls, engine::stats().calls));
                }
            }
            // The harness's own verbs: the same words.
            "wait" | "size" | "scheme" | "motion" | "ime" | "screenshot" | "mark" | "labels" => self.verb(w.clone(), t),
            "delta" => {
                let mut e = vec!["expect".to_string()];
                e.extend(w.iter().cloned());
                self.verb(e, t);
            }
            // A line of the harness's own vocabulary (`(host ...)`, BOINK_SPECS 6.3), the task
            // layer's verbs included (the harness passes those to `tasks::command`).
            "host" => {
                if w.len() < 2 {
                    return Err("usage: host VERB ...".into());
                }
                if w[1] == "surface" {
                    let [_, _, canvas, shot, share] = w.as_slice() else { return Err("usage: host surface CANVAS SHOT PERCENT".into()) };
                    return self.surface(canvas, shot, share);
                }
                if w[1] == "surface-center" {
                    let [_, _, canvas, width, height, color] = w.as_slice() else { return Err("usage: host surface-center CANVAS WIDTH HEIGHT RRGGBBAA".into()) };
                    return self.surface_center(canvas, (num(width)?, num(height)?), color);
                }
                if w[1] == "surface-png" {
                    let [_, _, canvas, path] = w.as_slice() else { return Err("usage: host surface-png CANVAS PATH".into()) };
                    return self.surface_png(canvas, path);
                }
                // `host wheel-at CANVAS FX FY DY`: `wheel` over a fraction of the box, not its middle.
                if w[1] == "wheel-at" {
                    let [_, _, canvas, fx, fy, dy] = w.as_slice() else { return Err("usage: host wheel-at CANVAS FX FY DY".into()) };
                    let part = |v: &str| v.parse::<f32>().map_err(|_| format!("not a number: {v}"));
                    return self.wheel_in_box(canvas, part(fx)?, part(fy)?, f64::from(part(dy)?));
                }
                // `host gpu-hold`, `host gpu-release`: sent and submitted lists stay unfinished.
                if w[1] == "gpu-hold" || w[1] == "gpu-release" {
                    crate::game::hold(w[1] == "gpu-hold");
                    return Ok(());
                }
                // `host expect fork-copies N`, `host expect job-copies N`: lists that the job glue
                // copied because they were not unique (jobs.rs; perf-010 P13, F8).
                if w.len() == 4 && w[1] == "expect" && (w[2] == "fork-copies" || w[2] == "job-copies") {
                    let counter = if w[2] == "fork-copies" { &crate::jobs::FORK_COPIES } else { &crate::jobs::JOB_COPIES };
                    let (got, want) = (counter.load(std::sync::atomic::Ordering::Relaxed), num(&w[3])?);
                    if u64::from(got) != want {
                        return Err(format!("{}: expected {want}, got {got}", w[2]));
                    }
                    return Ok(());
                }
                // The frame counters (framestats.rs, perf-010 T6, T7): `host frame-stats reset`,
                // `host expect frame-stats NAME [max] N`, `host expect copies NAME [max] N`.
                if w.len() == 3 && w[1] == "frame-stats" && w[2] == "reset" {
                    crate::framestats::reset();
                    return Ok(());
                }
                if (w.len() == 5 || w.len() == 6) && w[1] == "expect" && (w[2] == "frame-stats" || w[2] == "copies") {
                    let usage = "usage: host expect frame-stats|copies NAME [max] N";
                    let at_most = w.len() == 6;
                    if at_most && w[4] != "max" {
                        return Err(usage.into());
                    }
                    let got = crate::framestats::get(w[2] == "copies", &w[3]).ok_or_else(|| usage.to_string())?;
                    let want = num(&w[w.len() - 1])?;
                    if if at_most { got > want } else { got != want } {
                        return Err(format!("{} {}: expected {}{want}, got {got}", w[2], w[3], if at_most { "at most " } else { "" }));
                    }
                    return Ok(());
                }
                // `host gpu-task N`: the GPU handles that running tasks own.
                if w[1] == "gpu-task" {
                    let [_, _, n] = w.as_slice() else { return Err("usage: host gpu-task N".into()) };
                    let (got, want) = (crate::gpu_compute::task_handles(), num(n)?);
                    if got as u64 != want {
                        return Err(format!("{got} GPU handles of tasks, not {want}"));
                    }
                    return Ok(());
                }
                self.verb(w[1..].to_vec(), t);
            }
            "advance" => {
                let [_, ms] = w.as_slice() else { return Err("usage: advance MS".into()) };
                // The `every` subscriptions on the spec's clock, the simulation's clock (its
                // timers, `ctx.after!`), then the harness's animation clock and its frames; in
                // real mode the task layer's clock does not move.
                let left = self.tick_every(num(ms)?);
                if tasks::mode() == tasks::Mode::Sim {
                    tasks::command(&["advance".to_string(), left.to_string()]);
                    tasks::after_event();
                    if ui::run_after(&mut self.r.log) {
                        tasks::after_event();
                    }
                }
                self.verb(vec!["advance".into(), ms.clone()], t);
            }
            // `core.Worker` (GPU8): at most N job threads (before the first job); the job answers
            // delivered and their tasks run (the simulation has no wake of its own).
            "worker-pool" => {
                let [_, n] = w.as_slice() else { return Err("usage: worker-pool N".into()) };
                crate::jobs::set_limit(num(n)? as u32);
            }
            "await-work" => {
                tasks::await_work()?;
                tasks::after_event();
                if ui::run_after(&mut self.r.log) {
                    tasks::after_event();
                }
            }
            "until" => {
                let ms = num(w.get(1).ok_or("usage: until MS CHECK")?)?;
                if w.get(2).map(String::as_str) == Some("host") {
                    // A host check is the harness's own `until MS expect ...` (the task layer's
                    // failures stay, so it is not repeated as a step).
                    let mut u = vec!["until".to_string(), w[1].clone()];
                    u.extend(w[3..].iter().cloned());
                    self.verb(u, t);
                } else {
                    let check = Tokens { w: w[2..].to_vec(), nth: t.nth, given: t.given };
                    self.until(ms, &check)?;
                }
            }
            "expect-tasks" => {
                view::flush();
                let got = view::task_nodes();
                if got.as_slice() != &w[1..] {
                    let list: Vec<String> = got.iter().map(|a| format!("{a:?}")).collect();
                    return Err(format!("got [{}]", list.join(", ")));
                }
            }
            "expect-document-title" => {
                let [_, want] = w.as_slice() else { return Err("usage: expect-document-title \"T\"".into()) };
                let got = ui::blitz().shell.state().title;
                if got.as_deref() != Some(want.as_str()) {
                    return Err(format!("the title is {got:?}"));
                }
            }
            "wheel" => {
                let (l, rest) = loc(1)?;
                let Some((dy, more)) = rest.split_first() else { return Err("usage: wheel LOC DY [:mods M] [:zoom]".into()) };
                let dy: f64 = dy.parse().map_err(|_| format!("not a number: {dy}"))?;
                let o = Ptr::parse(more)?;
                let n = self.resolve(&l)?;
                let (x, y) = self.centre(n)?;
                if o.zoom {
                    crate::pointer::set_zoom();
                }
                self.wheel_at(x, y, dy, o.mods);
            }
            "drag" => {
                let (l, rest) = loc(1)?;
                let f: Vec<f32> = rest.iter().filter_map(|v| v.parse::<f32>().ok()).collect();
                if f.len() != 4 || rest.len() != 4 {
                    return Err("usage: drag LOC FX FY TX TY (fractions of the box)".into());
                }
                let n = self.actionable(&l)?;
                let bv = b();
                bv.resolve();
                let r = bv.doc.get_client_bounding_rect(n).ok_or("the element has no box")?;
                let at = |fx: f32, fy: f32| (r.x as f32 + fx * r.width as f32, r.y as f32 + fy * r.height as f32);
                let (x0, y0) = at(f[0], f[1]);
                let (x1, y1) = at(f[2], f[3]);
                // As the harness's `drag`: down, four moves, up; one event at a time.
                let mut evs = vec![
                    UiEvent::PointerMove(pointer(bv, x0, y0, MouseEventButtons::empty())),
                    UiEvent::PointerDown(pointer(bv, x0, y0, MouseEventButtons::from(MouseEventButton::Main))),
                ];
                for k in 1..=4 {
                    let q = k as f32 / 4.0;
                    evs.push(UiEvent::PointerMove(pointer(bv, x0 + (x1 - x0) * q, y0 + (y1 - y0) * q, MouseEventButtons::from(MouseEventButton::Main))));
                }
                evs.push(UiEvent::PointerUp(pointer(bv, x1, y1, MouseEventButtons::empty())));
                self.r.send(evs);
            }
            // A lazy each (WN4, `lazy.rs`): the box scrolls so that place FIRST is at its top, and the
            // step fails when the box then shows a count of rows other than COUNT.
            "scroll" => {
                let (l, rest) = loc(1)?;
                let [first, count] = rest else { return Err("usage: scroll LOC FIRST COUNT".into()) };
                let (first, count) = (num(first)?, num(count)?);
                let n = self.resolve(&l)?;
                let r = crate::lazy::goto_first(cur(), n, first as u32);
                self.r.settle();
                let (a, e) = r?;
                if a as u64 != first || e as u64 != first + count {
                    return Err(format!("the box shows {a} to {e}, not {first} to {}", first + count));
                }
            }
            "expect-range" => {
                let (l, rest) = loc(1)?;
                let [start, end, len] = rest else { return Err("usage: expect-range LOC START END LEN".into()) };
                let (start, end, len) = (num(start)?, num(end)?, num(len)?);
                let n = self.resolve(&l)?;
                let (a, e, total) = crate::lazy::range_of(cur(), n)?;
                if (a as u64, e as u64, total as u64) != (start, end, len) {
                    return Err(format!("the rows in view are {a} {e} {total}"));
                }
            }
            "expect-rect" => {
                let (l, rest) = loc(1)?;
                let want: Vec<f64> = rest.iter().filter_map(|v| v.parse::<f64>().ok()).collect();
                if want.len() != 4 || rest.len() != 4 {
                    return Err("usage: expect-rect LOC X Y W H".into());
                }
                let n = self.resolve(&l)?;
                let bv = b();
                bv.resolve();
                let r = bv.doc.get_client_bounding_rect(n).ok_or("the element has no box")?;
                let near = |a: f64, b: f64| (a - b).abs() <= 0.5;
                if !(near(r.x, want[0]) && near(r.y, want[1]) && near(r.width, want[2]) && near(r.height, want[3])) {
                    return Err(format!("the rect is {:.1} {:.1} {:.1} {:.1}", r.x, r.y, r.width, r.height));
                }
            }
            // The typed parity checks (BOINK_SPECS 6.5): the harness checks of the same
            // meaning (`expect css`, `animating`, `animations`, `keyframes`, `frames`,
            // `scroll viewport`, `entry`), on the element a spec locator names.
            "expect-css" => {
                let (l, rest) = loc(1)?;
                let [prop, want] = rest else { return Err("usage: expect-css LOC PROP \"V\"".into()) };
                let n = self.resolve(&l)?;
                let bv = b();
                bv.resolve();
                let got = bv.doc.resolved_style_value(n, prop);
                if got != *want && six_digits(&got) != six_digits(want) {
                    return Err(format!("{prop} is {got:?}"));
                }
            }
            "expect-animating" => {
                let want = match w.get(1).map(String::as_str) {
                    Some("true") => true,
                    Some("false") => false,
                    _ => return Err("usage: expect-animating true|false".into()),
                };
                self.r.resolve_all();
                // A mounted `frame` subscription needs frames too (A9).
                let got = ui::all().is_animating() || ui::frames_mounted();
                if got != want {
                    return Err(format!("animating is {got}"));
                }
            }
            "expect-animations" => {
                let (l, rest) = loc(1)?;
                let (want, subtree) = match rest {
                    [k] => (num(k)?, false),
                    [k, s] if s == "subtree" => (num(k)?, true),
                    _ => return Err("usage: expect-animations LOC N [subtree]".into()),
                };
                let n = self.resolve(&l)?;
                let bv = b();
                bv.resolve();
                let got = bv.doc.get_animations(n, subtree).len() as u64;
                if got != want {
                    return Err(format!("{got} animation(s)"));
                }
            }
            "expect-keyframes" | "expect-frames" => {
                let [_, want] = w.as_slice() else { return Err(format!("usage: {cmd} N")) };
                view::flush();
                let got = if cmd == "expect-keyframes" { ui::all().keyframes() as u64 } else { view::v().frame_fires };
                if got != num(want)? {
                    return Err(if cmd == "expect-keyframes" { format!("{got} built-in spec(s) registered") } else { format!("{got} frame callback(s) ran") });
                }
            }
            "expect-entry" => {
                let (l, rest) = loc(1)?;
                let [want] = rest else { return Err("usage: expect-entry LOC \"E\"".into()) };
                let n = self.resolve(&l)?;
                let got = b().text_content(n);
                if !got.split(", ").any(|e| e == want) {
                    return Err(format!("no such entry in {got:?}"));
                }
            }
            "expect-scroll" => {
                let [_, x, y] = w.as_slice() else { return Err("usage: expect-scroll X Y".into()) };
                let (Ok(x), Ok(y)) = (x.parse::<f64>(), y.parse::<f64>()) else { return Err("usage: expect-scroll X Y".into()) };
                let bv = b();
                bv.resolve();
                let s = bv.doc.viewport_scroll();
                let near = |a: f64, b: f64| (a - b).abs() <= 0.5;
                if !(near(s.x, x) && near(s.y, y)) {
                    return Err(format!("the scroll offsets are {:.1} {:.1}", s.x, s.y));
                }
            }
            "bench" => {
                if w.get(1).map(String::as_str) != Some("wheel") {
                    return Err("usage: bench wheel LOC DY FRAMES".into());
                }
                let (l, rest) = loc(2)?;
                let [dy, frames] = rest else { return Err("usage: bench wheel LOC DY FRAMES".into()) };
                let dy: f64 = dy.parse().map_err(|_| format!("not a number: {dy}"))?;
                let frames = num(frames)? as usize;
                let n = self.resolve(&l)?;
                let (x, y) = self.centre(n)?;
                let what = describe(b(), n);
                self.r.bench_wheel(&what, x, y, dy, frames.min(10_000));
            }
            // Picked files (BOINK_SPECS 6.13, 6.17): the setup's files get handles, then the
            // file input's `change` gets the first one's line; a drop runs its `drop` handlers
            // first, as a drop on the web's file input.
            "files" | "drop" => {
                let (l, names) = loc(1)?;
                if names.is_empty() {
                    return Err(format!("usage: {cmd} LOC \"NAME\"..."));
                }
                // As Playwright's `setInputFiles`: the input need not be visible, only enabled.
                let n = self.resolve(&l)?;
                if disabled(n) {
                    return Err("the element is disabled".into());
                }
                let k = cur();
                if !ui::is_file_input(k, n) {
                    return Err(format!("{cmd} needs <input type=file>, got {}", describe(b(), n)));
                }
                let (lines, _refused) = crate::store::pick_setup(names)?;
                if cmd == "drop" {
                    let p = ui::element_event(k, n, "drop", "");
                    ui::run(k, p, &mut self.r.log);
                }
                if ui::is_file_input(k, n) {
                    let p = ui::picked(k, n, &lines);
                    ui::run(k, p, &mut self.r.log);
                }
                self.r.settle();
            }
            "expect-storage" | "expect-no-storage" => {
                let key = w.get(1).ok_or_else(|| format!("usage: {cmd} \"KEY\" ..."))?;
                match (crate::store::local(key), w.get(2)) {
                    (Some(v), Some(want)) if v == *want => {}
                    (Some(v), _) => return Err(format!("{} is {}", quote(key), quote(&v))),
                    (None, Some(_)) => return Err(format!("no {} in storage", quote(key))),
                    (None, None) => {}
                }
            }
            "storage-changed" => {
                let (key, value) = match w.as_slice() {
                    [_, key] => (key, None),
                    [_, key, value] => (key, Some(value.as_str())),
                    _ => return Err("usage: storage-changed \"KEY\" [\"VALUE\"]".into()),
                };
                crate::store::changed_local(key, value);
                let p = ui::storage_event(cur(), &format!("0\t{key}"));
                ui::run(cur(), p, &mut self.r.log);
                self.r.settle();
            }
            "expect-saved" => {
                let [_, name, want] = w.as_slice() else { return Err("usage: expect-saved \"NAME\" \"TEXT\"".into()) };
                match crate::store::saved(name) {
                    Ok(got) if got == want.as_bytes() => {}
                    Ok(got) => return Err(format!("{} has {}", quote(name), quote(&String::from_utf8_lossy(&got)))),
                    Err(names) => return Err(format!("no save to {}; saved: {}", quote(name), names.iter().map(|x| quote(x)).collect::<Vec<_>>().join(", "))),
                }
            }
            "reload" => self.reload()?,
            // RT11: the window manager's close of the main window (`ui::close_request`): its
            // `on_close` runs; else, with a leave guard mounted, the harness answers the question
            // (Cancel, unless `(host dialog discard)`): a Cancel holds the close. The app runs on.
            "close-window" => {
                self.close_held = match ui::close_request(0) {
                    ui::Close::Handler(p) => {
                        ui::run(0, p, &mut self.r.log);
                        self.r.settle();
                        "none"
                    }
                    ui::Close::Ask(ws) if !ws.iter().all(|&w| ui::ask_discard(w, true)) => "close",
                    _ => "none",
                };
            }
            "expect-held" => {
                let [_, want] = w.as_slice() else { return Err("usage: expect-held \"close|none\"".into()) };
                if self.close_held != want {
                    return Err(format!("the close is {}", quote(self.close_held)));
                }
            }
            // The router's port (RT5, `nav.rs`): `navigate` is a push as `Router.push!` makes it, `back` and
            // `forward` the host's history, and `expect-current-location` the entry's URL.
            "navigate" => {
                let [_, url] = w.as_slice() else { return Err("usage: navigate \"URL\"".into()) };
                crate::nav::push(url, ui::scroll_y());
                self.deliver_nav();
            }
            "back" | "forward" => {
                if !crate::nav::go(if cmd == "back" { -1 } else { 1 }, ui::scroll_y()) {
                    return Err(format!("there is no page to go {} to", if cmd == "back" { "back" } else { "forward" }));
                }
                self.deliver_nav();
            }
            "expect-current-location" => {
                let [_, want] = w.as_slice() else { return Err("usage: expect-current-location \"URL\"".into()) };
                let got = crate::nav::current();
                if got != *want {
                    return Err(format!("the location is {}", quote(&got)));
                }
            }
            _ => return Err(format!("the Blitz driver does not read {cmd} (Step.blitz_runs and this driver disagree)")),
        }
        self.taken(f0)
    }
}

/// `disabled` (with its fieldset), or `aria-disabled="true"`.
fn disabled(n: NodeId) -> bool {
    let bv = b();
    if bv.attr(n, "aria-disabled").as_deref() == Some("true") {
        return true;
    }
    // `child`: the ancestor of `n` just below `a` (a disabled fieldset does not disable the
    // controls in its first `legend`, as HTML says; Blitz patch 0023).
    let mut at = Some(n);
    let mut child = None;
    while let Some(a) = at {
        if bv.doc.get_node(a).and_then(|x| x.element_data()).is_some() && bv.attr(a, "disabled").is_some() {
            if a == n {
                return true;
            }
            if bv.tag(a).as_deref() == Some("fieldset") {
                let first_legend = bv.doc.get_node(a).and_then(|f| f.children.iter().copied().find(|&c| bv.tag(c).as_deref() == Some("legend")));
                if child.is_none() || child != first_legend {
                    return true;
                }
            } else {
                return false;
            }
        }
        child = Some(a);
        at = bv.doc.get_node(a).and_then(|x| x.parent);
    }
    false
}

/// Split ` # L:C` off a step line: the canonical step and its place.
fn split_place(line: &str) -> (String, String) {
    let line = line.trim();
    match line.rfind(" # ") {
        Some(at) => (line[..at].to_string(), line[at + 3..].to_string()),
        None => (line.to_string(), "1:1".to_string()),
    }
}

/// The task layer's trace lines since the last call (the simulation's `  @T ...`, the old
/// `--script` output's), to standard error: the gate compares them with `NAME.trace` (SP4e).
fn trace_out() {
    let t = tasks::take_trace();
    if !t.is_empty() {
        eprint!("{t}");
    }
}

/// Run the step lines of `path` on the linked app and print the verdict lines.
pub fn run(path: &str, check: bool) -> i32 {
    crate::pointer::use_virtual_clock();
    let src = match std::fs::read_to_string(path) {
        Ok(s) => s,
        Err(e) => {
            println!("error 1:1: cannot read {path}: {e}");
            return 2;
        }
    };
    // The lines: `test "NAME"`, the setup lines, then the steps.
    let mut head = None;
    let mut flags = String::new();
    // `(initial-location URL)`: the app starts at that route (`--route=`, the router's first entry).
    let mut route: Option<String> = None;
    let mut seed: Option<String> = None;
    let mut files: Vec<(String, String, String)> = Vec::new();
    let mut stored: Vec<(bool, String, String)> = Vec::new();
    let mut lines = Vec::new();
    for (i, raw) in src.lines().enumerate() {
        if i >= MAX_STEPS {
            println!("error 1:1: more than {MAX_STEPS} lines");
            return 2;
        }
        let Some(t) = tokenize(raw) else {
            println!("error 1:1: line {} of {path} does not tokenize", i + 1);
            return 2;
        };
        if t.w.is_empty() {
            continue;
        }
        if head.is_none() {
            if t.w.len() != 2 || t.w[0] != "test" {
                println!("error 1:1: the step lines start with test \"NAME\"");
                return 2;
            }
            head = Some(raw.trim().to_string());
            continue;
        }
        if lines.is_empty() && matches!(t.w[0].as_str(), "app" | "args" | "seed" | "initial-location" | "file" | "local-storage" | "session-storage") {
            match t.w[0].as_str() {
                "app" => {}
                "args" if t.w.len() == 2 => flags = t.w[1].clone(),
                "initial-location" if t.w.len() == 2 => route = Some(t.w[1].clone()),
                // `(seed N)`: the task layer's simulation with that seed (the old `sim N`).
                "seed" if t.w.len() == 2 => seed = Some(t.w[1].clone()),
                // `(file NAME TYPE TEXT)`: a file of the task layer's simulated file system, and
                // one the `files` and `drop` steps pick.
                "file" if t.w.len() == 4 => files.push((t.w[1].clone(), t.w[2].clone(), t.w[3].clone())),
                // The store before the start (`store.rs`).
                "local-storage" | "session-storage" if t.w.len() == 3 => stored.push((t.w[0] == "session-storage", t.w[1].clone(), t.w[2].clone())),
                other => {
                    println!("{}\nerror 1:1: the Blitz driver does not read the setup item {other}", head.unwrap_or_default());
                    return 1;
                }
            }
            continue;
        }
        let (step, place) = split_place(raw);
        lines.push(Line { step, place, t });
    }
    let Some(head) = head else {
        println!("error 1:1: no test line in {path}");
        return 2;
    };
    if let Some(r) = route {
        flags = if flags.is_empty() { format!("--route={r}") } else { format!("{flags}\n--route={r}") };
    }
    let mut stdout = std::io::stdout().lock();
    let _ = writeln!(stdout, "{head}");

    // Spec mode (`store.rs`): the store in memory, seeded; the setup's files to pick.
    crate::store::enter_spec_mode();
    for (session, k, v) in &stored {
        crate::store::seed(*session, k, v);
    }
    for (name, mime, text) in &files {
        crate::store::add_setup_file(name, mime, text);
    }
    engine::init(check);
    crate::anim::use_virtual();
    ui::start_blitz(480, 640, 1.0, crate::fonts::Fonts::Bundled);
    let flags = crate::tape::flags().unwrap_or(flags);
    engine::start(&flags);
    // The task layer: the simulation with a `seed`; else real (the harness's mode), which a
    // first step `host real` starts itself (as the old `real` line: the same mode, so a spec
    // that says it runs alike on the DVUI driver, whose task layer records until then).
    let real_first = lines.first().is_some_and(|l| l.t.w.len() == 2 && l.t.w[0] == "host" && l.t.w[1] == "real");
    // A `host sim` step starts the simulation after the host lines of its world (`route`,
    // `ws`, `process` ...; the old task scripts, SP4e): until then the task layer records, as
    // the DVUI driver's and the old `--script` driver's.
    let sim_later = lines.iter().any(|l| l.t.w.len() == 2 && l.t.w[0] == "host" && l.t.w[1] == "sim");
    match &seed {
        Some(n) => {
            tasks::command(&["sim".to_string(), n.clone()]);
        }
        None if real_first || sim_later => {}
        None => tasks::enable_real_with(crate::completion::Waker::headless()),
    }
    // The simulated file system has the files too (the real task layer reads the real one).
    if tasks::mode() != tasks::Mode::Real {
        for (name, _, text) in &files {
            tasks::command(&["file".to_string(), name.clone(), text.clone()]);
        }
    }
    let r = Run {
        exit_heap: Some(0),
        marks: HashMap::new(),
        failures: 0,
        out: String::new(),
        log: Vec::new(),
        // A host line's file (a rect or pixel golden) is a path from the directory the
        // driver runs in, the repo root (SP4c; the lines file is in a gate's work directory).
        dir: std::path::PathBuf::new(),
        // `BOINK_BLESS=1` writes the goldens the host lines name, as the harness did.
        bless: std::env::var_os("BOINK_BLESS").is_some_and(|v| v == "1"),
        main_gone: false,
        updates0: 0,
        // The spec's own path (scripts/spec-driver.sh sets it): `allocs NAME` keys its limit
        // by it, `m3/todos.NAME` for tests/blitz/m3/todos.scm, as the harness keyed the
        // script's.
        script: std::path::PathBuf::from(std::env::var("BOINK_SPEC_SOURCE").ok().filter(|p| !p.is_empty()).unwrap_or_else(|| path.to_string())),
        limits: None,
    };
    // `expect-writes` before the first action: the ops of the start.
    let mut s = Spec { r, ops0: 0, base: Counted::default(), check, said: Vec::new(), flags: flags.clone(), vnow: 0, every_next: HashMap::new(), close_held: "none" };
    // `expect-react`'s window starts at each action step; the counters are read only in a spec
    // with a checkpoint, so no other spec's run does more than its steps.
    let checkpoints = lines.iter().any(|l| l.t.w[0] == "expect-react");
    s.r.settle();
    trace_out();
    let deadline = Instant::now() + Duration::from_secs(MAX_SECONDS);
    let mut failed = 0;
    if let Err(why) = s.taken(0) {
        let _ = writeln!(stdout, "error 1:1: the start failed: {why}");
        failed = usize::MAX;
    } else {
        for (i, l) in lines.iter().enumerate() {
            let n = i + 1;
            if failed != 0 {
                let _ = writeln!(stdout, "skip {n} {}", l.step);
                continue;
            }
            s.r.out.clear();
            // `allocs NAME` checks the last update of the step before it (the harness's rule).
            if !(l.t.w[0] == "host" && l.t.w.get(1).map(String::as_str) == Some("allocs")) {
                s.r.updates0 = engine::stats().updates;
            }
            // A check leaves the current window as it was (only the steps that act choose it,
            // the harness's rule): the keys of a later `press` go where the last action was.
            let check = l.t.w[0].starts_with("expect-") || l.t.w[0] == "until" || (l.t.w[0] == "host" && l.t.w.get(1).map(String::as_str) == Some("expect"));
            if checkpoints && acts(&l.t.w) {
                s.base = Counted::now();
            }
            let saved = cur();
            let res = if Instant::now() > deadline { Err(format!("the spec is over its limit of {MAX_SECONDS} s")) } else { s.step(&l.t) };
            if check {
                set_cur(saved);
            }
            if !l.t.w[0].starts_with("expect-") {
                s.r.finish_blitz_animations();
            }
            let res = res.and_then(|()| s.taken(0));
            trace_out();
            match res {
                Ok(()) => {
                    let _ = writeln!(stdout, "ok {n} {}", l.step);
                }
                Err(why) => {
                    let _ = writeln!(stdout, "fail {n} {} # {}: {why}", l.step, l.place);
                    failed = n;
                }
            }
            for line in std::mem::take(&mut s.said) {
                let _ = writeln!(stdout, "{line}");
            }
            let _ = stdout.flush();
        }
        let total = lines.len();
        let _ = if failed == 0 { writeln!(stdout, "passed {total} of {total}") } else { writeln!(stdout, "failed at step {failed} of {total}") };
    }
    // The end, as the harness's: no task, node, window or Roc allocation left.
    let mut dirty = Vec::new();
    if !tasks::shutdown() {
        dirty.push("tasks left at exit".to_string());
    }
    trace_out();
    // R14: an abandoned task (a crash in a task tree) leaks what its dead frames held, as
    // the old `--script` driver allowed (its amount differs between builds: not golden).
    let abandoned = tasks::abandoned();
    // The run's hole and keys calls (the old `--script`'s `BOINK_SCRIPT_CALLS` line): the gate
    // holds the sched specs to their limits with it (scripts/spec-driver.sh, SCHED_CALLS).
    eprintln!("[host] calls {}", engine::stats().calls);
    engine::unmount();
    view::flush();
    let left = ui::all().canon();
    if !left.is_empty() {
        dirty.push(format!("nodes left in <body> after unmount: {left:?}"));
    }
    if ui::all().open().len() > 1 {
        dirty.push("windows open after unmount".to_string());
    }
    view::v().blitz = None;
    engine::deinit();
    tasks::deinit();
    // The engine frees all it allocated, or at most `(host exit-heap MAX)` bytes (perf pass,
    // E8; the harness's rule).
    let heap = engine::stats().heap;
    if let Some(max) = s.r.exit_heap {
        if heap > max {
            dirty.push(format!("engine heap after deinit: {heap} bytes, at most {max} expected"));
        }
    }
    let live = roc::live();
    if live != 0 && engine::keep_abandoned() == 0 && abandoned == 0 {
        dirty.push(format!("live Roc allocations at exit: {live}"));
    }
    if roc::EXPECTS_FAILED.load(std::sync::atomic::Ordering::Relaxed) > 0 {
        dirty.push("an inline expect failed".to_string());
    }
    for d in &dirty {
        let _ = writeln!(stdout, "FAIL {d}");
    }
    let _ = stdout.flush();
    if !dirty.is_empty() {
        3
    } else if failed == 0 && !lines.is_empty() {
        0
    } else {
        1
    }
}
