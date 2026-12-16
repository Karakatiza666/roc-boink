//! The task script driver (milestone M1): the DVUI host's script vocabulary
//! (`platforms/dvui/host/script.zig`) on the headless text DOM, so the scheduler suites
//! of the DVUI platform run here with the same steps, the same task trace and the same
//! verdict line. `app --script FILE`.
//!
//! Lines are tokens: words, double-quoted strings (`\n`, `\t`, `\"`, `\\`), `@n` (the
//! nth match), and a comment from a `#` followed by a space. The first line may be
//! `args "..."` (the flags `init!` gets). Commands:
//!
//!     click SEL | toggle SEL | submit SEL | type SEL "text" | fire SEL EVENT "data"
//!     expect text SEL "t" | texts SEL "t"... | attr SEL NAME "v" | checked SEL true|false
//!     expect count SEL N | law | tasks "arg"... | model "m" | blocks N | dom "canon"
//!     expect calls N        hole and keys calls of the last mount or refresh (the DVUI
//!                           driver's `expect calls`; `engine::Stats::last_calls`)
//!     until MS expect ...   (real mode) run the loop until the expectation holds, at most MS
//!     and the task layer's (`tasks::command`: sim, advance, route, ws, file, ...)
//!
//! SEL is CSS-like (`tag`, `#id`, `.class`, `[name=value]`, descendants), on the html
//! the app renders. An event goes to the target's own handler (as DVUI's widgets); the
//! target must be the one match with a handler for the event, or the `@n`th. After each
//! event (and each task command) the step runs the tasks it started until none is
//! runnable, then checks the task layer, inline `expect`s, the render law and the
//! engine's convention check. Output: `ok N: LINE` per line (`(K ops)` when it fired an
//! event), the task trace lines (`  @MS ...`), a `FAIL line N` and the end line. The
//! ops count is this host's (DVUI's step lines count hole calls and tree ops instead).
//! `BOINK_SCRIPT_CALLS=1` prints the engine's hole and keys calls to stderr: those of each
//! step that made any (`[host] line N calls K`) and of the whole run at the end (`[host]
//! calls N`; docs/gpu/blitz-design.md 12, "Q11", the ticker).

use crate::engine;
use crate::roc;
use crate::router::{self, Pending};
use crate::tasks;
use crate::view;
use std::io::Write;
use std::sync::atomic::Ordering;

const MAX_STEPS: usize = 10_000;

pub(crate) struct Tokens {
    pub(crate) w: Vec<String>,
    pub(crate) nth: usize,
    pub(crate) given: bool,
}

/// Split a line into tokens; None on a syntax error.
pub(crate) fn tokenize(line: &str) -> Option<Tokens> {
    let b = line.as_bytes();
    let mut t = Tokens { w: Vec::new(), nth: 0, given: false };
    let mut i = 0;
    while i < b.len() {
        let c = b[i];
        if c == b' ' || c == b'\t' || c == b'\r' {
            i += 1;
            continue;
        }
        if c == b'#' && (i + 1 == b.len() || b[i + 1] == b' ' || b[i + 1] == b'\t') {
            break;
        }
        if c == b'"' {
            let mut s = Vec::new();
            i += 1;
            loop {
                if i >= b.len() {
                    return None;
                }
                let d = b[i];
                if d == b'"' {
                    break;
                }
                if d == b'\\' {
                    i += 1;
                    if i >= b.len() {
                        return None;
                    }
                    s.push(match b[i] {
                        b'n' => b'\n',
                        b't' => b'\t',
                        // The canonical step lines (`Emit.quote`) also escape a carriage return;
                        // only the spec host reads them, so the release hosts keep their bytes.
                        #[cfg(feature = "spec")]
                        b'r' => b'\r',
                        x => x,
                    });
                } else {
                    s.push(d);
                }
                i += 1;
            }
            i += 1;
            t.w.push(String::from_utf8_lossy(&s).into_owned());
            continue;
        }
        let start = i;
        while i < b.len() && b[i] != b' ' && b[i] != b'\t' && b[i] != b'\r' {
            i += 1;
        }
        let w = &line[start..i];
        if w.len() > 1 && w.starts_with('@') {
            t.nth = w[1..].parse().ok()?;
            t.given = true;
            continue;
        }
        t.w.push(w.to_string());
    }
    Some(t)
}

struct Run {
    line: usize,
    text: String,
    failed: bool,
    events: usize,
    expects_seen: usize,
    out: String,
}

fn dom() -> &'static mut crate::opdom::Dom {
    &mut view::v().dom
}

impl Run {
    fn fail(&mut self, msg: &str) {
        if self.failed {
            return;
        }
        self.failed = true;
        self.out.push_str(&format!("FAIL line {}: {}\n  {msg}\n", self.line, self.text));
    }

    fn matches(&self, sel: &str) -> Vec<usize> {
        view::flush();
        dom().query_all(sel)
    }

    fn pick(&mut self, sel: &str, nth: usize) -> Option<usize> {
        let list = self.matches(sel);
        if nth >= list.len() {
            self.fail(&format!("{} match(es) for {sel}, wanted @{nth}", list.len()));
            return None;
        }
        Some(list[nth])
    }

    /// The nth match with its own handler for `event`; without `@n`, the only one.
    fn target(&mut self, sel: &str, t: &Tokens, event: &str) -> Option<(usize, u32, u32)> {
        let list = self.matches(sel);
        let with: Vec<(usize, u32, u32)> = list
            .iter()
            .filter_map(|&n| dom().handlers_for(n, event, false).first().map(|&(b, h)| (n, b, h)))
            .collect();
        if with.len() >= 2 && !t.given {
            let mut msg = format!("{} elements match {sel} with a \"{event}\" handler; add @n to pick one:", with.len());
            for (k, &(n, _, _)) in with.iter().enumerate().take(8) {
                msg.push_str(&format!("\n    @{k}: {}", describe(n)));
            }
            self.fail(&msg);
            return None;
        }
        if t.nth < with.len() {
            return Some(with[t.nth]);
        }
        self.fail(&format!(
            "no element matches the selector with a \"{event}\" handler: {sel} @{} ({} match(es) without one)",
            t.nth,
            list.len() - with.len()
        ));
        None
    }

    fn fire(&mut self, target: (usize, u32, u32), data: &str) {
        let (_, block, handler) = target;
        view::flush();
        if !engine::dispatch(block, handler, data) {
            self.fail("the block of the handler is gone");
            return;
        }
        self.events += 1;
        self.after_step();
    }

    /// ST9: the keys another process wrote to the storage file reach the `storage`
    /// subscriptions of the page. True when one fired.
    fn deliver_storage(&mut self) -> bool {
        let mut fired = false;
        for key in crate::store::take_external() {
            let mut out = Vec::new();
            router::fire_storage_subs(&view::v().dom.subs, &mut out, &format!("0\t{key}"));
            for p in out {
                if let Pending::Fire { block, sub, data, .. } = p {
                    fired |= engine::fire(block, sub, &data);
                }
            }
        }
        fired
    }

    /// The checks after the mount and after every event or task command.
    fn after_step(&mut self) {
        self.deliver_storage();
        tasks::after_event();
        if let Some(m) = tasks::take_failure() {
            self.fail(&format!("tasks: {m}"));
        }
        let failed = roc::EXPECTS_FAILED.load(Ordering::Relaxed);
        if failed != self.expects_seen {
            let n = failed - self.expects_seen;
            self.expects_seen = failed;
            self.fail(&format!("{n} inline expect(s) failed (standard error has the message)"));
        }
        self.law();
        let rep = engine::check_report();
        if !rep.is_empty() {
            self.fail(&format!("engine check: {}", rep.join("\n")));
        }
    }

    fn law(&mut self) {
        if let Some((got, want)) = view::law() {
            self.fail(&format!("render law broken\n  dom:    {got}\n  render: {want}"));
        }
    }

    fn step(&mut self, t: &Tokens) {
        let w = &t.w;
        let cmd = w[0].as_str();
        match cmd {
            "args" => {
                if self.line != 1 || w.len() != 2 {
                    self.fail("args takes one string and goes first");
                }
            }
            "click" | "submit" => {
                if w.len() != 2 {
                    return self.fail(&format!("usage: {cmd} SEL [@n]"));
                }
                if let Some(h) = self.target(&w[1], t, cmd) {
                    self.fire(h, "");
                }
            }
            "type" => {
                if w.len() != 3 {
                    return self.fail("usage: type SEL \"text\" [@n]");
                }
                if let Some(h) = self.target(&w[1], t, "input") {
                    self.fire(h, &w[2]);
                }
            }
            "toggle" => {
                if w.len() != 2 {
                    return self.fail("usage: toggle SEL [@n]");
                }
                if let Some(h) = self.target(&w[1], t, "change") {
                    let on = dom().attr(h.0, "checked").is_some();
                    self.fire(h, if on { "false" } else { "true" });
                }
            }
            "fire" => {
                if w.len() != 4 {
                    return self.fail("usage: fire SEL EVENT \"data\" [@n]");
                }
                if let Some(h) = self.target(&w[1], t, &w[2]) {
                    self.fire(h, &w[3]);
                }
            }
            "expect" if self.expect(t) => {}
            // M4: `until MS expect ...` (real mode): run the loop until the expectation
            // holds, at most MS of wall time (the DVUI driver's `until`).
            "until" if w.len() >= 3 && w[2] == "expect" => {
                let Ok(ms) = w[1].parse::<u64>() else { return self.fail("usage: until MS expect ...") };
                if tasks::mode() != tasks::Mode::Real {
                    return self.fail("until needs `real` first");
                }
                let inner = Tokens { w: w[2..].to_vec(), nth: t.nth, given: t.given };
                let deadline = std::time::Instant::now() + std::time::Duration::from_millis(ms);
                loop {
                    let mark = self.out.len();
                    self.step(&inner);
                    if !self.failed || std::time::Instant::now() >= deadline {
                        if self.failed {
                            self.out.push_str(&format!("  (after {ms} ms)\n"));
                        }
                        break;
                    }
                    self.failed = false;
                    self.out.truncate(mark);
                    tasks::run_for(10_000_000);
                    if self.deliver_storage() {
                        self.after_step();
                    }
                }
            }
            _ => {
                if tasks::command(w) {
                    self.after_step();
                } else if cmd == "expect" {
                    self.fail("unknown expect");
                } else {
                    self.fail(&format!("unknown command {cmd}"));
                }
            }
        }
    }

    /// The driver's expectations; false for the task layer's.
    fn expect(&mut self, t: &Tokens) -> bool {
        let w = &t.w[1..];
        if w.is_empty() {
            self.fail("expect what?");
            return true;
        }
        match (w[0].as_str(), w.len()) {
            ("law", 1) => self.law(),
            ("text", 3) => {
                if let Some(n) = self.pick(&w[1], t.nth) {
                    let got = dom().text_content(n);
                    if got != w[2] {
                        self.fail(&format!("text of {}: expected \"{}\", got \"{got}\"", w[1], w[2]));
                    }
                }
            }
            ("attr", 4) => {
                if let Some(n) = self.pick(&w[1], t.nth) {
                    let got = dom().attr(n, &w[2]).unwrap_or("<none>".into());
                    if got != w[3] {
                        self.fail(&format!("{} of {}: expected \"{}\", got \"{got}\"", w[2], w[1], w[3]));
                    }
                }
            }
            ("checked", 3) => {
                if let Some(n) = self.pick(&w[1], t.nth) {
                    let got = dom().attr(n, "checked").is_some();
                    if (w[2] == "true") != got {
                        self.fail(&format!("checked of {}: expected {}, got {got}", w[1], w[2]));
                    }
                }
            }
            ("texts", n) if n >= 2 => {
                let list = self.matches(&w[1]);
                let got: Vec<String> = list.iter().map(|&h| dom().text_content(h)).collect();
                if got.len() != n - 2 || got.iter().zip(&w[2..]).any(|(a, b)| a != b) {
                    let mut all = String::new();
                    for g in &got {
                        all.push_str(g);
                        all.push('|');
                    }
                    self.fail(&format!("texts of {}: got {all}", w[1]));
                }
            }
            ("count", 3) => {
                let got = self.matches(&w[1]).len();
                match w[2].parse::<usize>() {
                    Ok(want) if want == got => {}
                    Ok(want) => self.fail(&format!("count: expected {want}, got {got}")),
                    Err(_) => self.fail(&format!("not a number: {}", w[2])),
                }
            }
            ("calls", 2) => {
                let got = engine::stats().last_calls;
                if w[1].parse::<u64>().ok() != Some(got) {
                    self.fail(&format!("hole calls of the last step: expected {}, got {got}", w[1]));
                }
            }
            ("blocks", 2) => {
                let got = engine::live_blocks() as usize;
                if w[1].parse::<usize>().ok() != Some(got) {
                    self.fail(&format!("live blocks: expected {}, got {got}", w[1]));
                }
            }
            ("model", 2) => {
                let got = engine::inspect();
                if got != w[1] {
                    self.fail(&format!("model: expected {}, got {got}", w[1]));
                }
            }
            ("dom", 2) => {
                view::flush();
                let got = dom().canon(dom().root);
                if got != w[1] {
                    self.fail(&format!("dom:\n  expected {}\n  got      {got}", w[1]));
                }
            }
            ("tasks", n) => {
                view::flush();
                let got = view::task_nodes();
                if got.len() != n - 1 || got.iter().zip(&w[1..]).any(|(a, b)| a != b) {
                    let list: Vec<String> = got.iter().map(|a| format!("\"{a}\"")).collect();
                    self.fail(&format!("tasks: expected {}, got {}: {}", n - 1, got.len(), list.join(" ")));
                }
            }
            _ => return false,
        }
        true
    }
}

/// `tag#id.class text "..."` of a node, for messages.
fn describe(n: usize) -> String {
    let d = dom();
    let mut s = match &d.nodes[n].kind {
        crate::opdom::Kind::Element { tag, .. } => tag.clone(),
        _ => "#text".into(),
    };
    if let Some(id) = d.attr(n, "id") {
        s.push_str(&format!("#{id}"));
    }
    if let Some(cl) = d.attr(n, "class") {
        for c in cl.split_whitespace() {
            s.push_str(&format!(".{c}"));
        }
    }
    let txt = d.text_content(n);
    if !txt.is_empty() {
        s.push_str(&format!(" text \"{}\"", txt.chars().take(40).collect::<String>()));
    }
    s
}

/// Run script `path` on the linked app; exit status 0 when every step passed and nothing
/// is left at the end (live Roc allocations, DOM nodes, tasks, fiber stacks).
pub fn run(path: &str, check: bool) -> i32 {
    let src = match std::fs::read_to_string(path) {
        Ok(s) => s,
        Err(e) => {
            println!("cannot read {path}: {e}");
            return 2;
        }
    };
    let mut stdout = std::io::stdout().lock();
    let mut r = Run { line: 0, text: "(mount)".into(), failed: false, events: 0, expects_seen: 0, out: String::new() };
    let flags = src
        .lines()
        .next()
        .and_then(tokenize)
        .filter(|t| t.w.len() == 2 && t.w[0] == "args")
        .map(|t| t.w[1].clone())
        .unwrap_or_default();
    engine::init(check);
    engine::start(&flags);
    r.after_step();
    view::flush();
    let nodes = dom().order().len() - 1;
    r.out.push_str(&format!("mount: {} blocks, {nodes} nodes\n", engine::live_blocks()));
    let calls = std::env::var_os("BOINK_SCRIPT_CALLS").is_some_and(|v| v == "1");
    let mut n = 0;
    for line in src.split('\n') {
        n += 1;
        if n > MAX_STEPS {
            r.fail(&format!("more than {MAX_STEPS} lines"));
            break;
        }
        r.line = n;
        r.text = line.trim_matches([' ', '\t', '\r']).to_string();
        let Some(t) = tokenize(line) else {
            r.fail("syntax error");
            break;
        };
        if t.w.is_empty() {
            continue;
        }
        let events = r.events;
        let ops0 = view::v().applied;
        let calls0 = engine::stats().calls;
        r.step(&t);
        if calls && engine::stats().calls > calls0 {
            eprintln!("[host] line {n} calls {}", engine::stats().calls - calls0);
        }
        if r.failed {
            break;
        }
        if r.events > events {
            let ops = view::v().applied - ops0;
            r.out.push_str(&format!("ok {n}: {} ({ops} ops)\n", r.text));
        } else {
            r.out.push_str(&format!("ok {n}: {}\n", r.text));
        }
        r.out.push_str(&tasks::take_trace());
        // Each step's lines go out at once: a crash or a kill keeps what ran.
        let _ = stdout.write_all(std::mem::take(&mut r.out).as_bytes());
        let _ = stdout.flush();
    }
    if !tasks::shutdown() {
        r.fail("tasks left at exit");
    }
    r.out.push_str(&tasks::take_trace());
    let abandoned = tasks::abandoned() + engine::keep_abandoned();
    if calls {
        eprintln!("[host] calls {}", engine::stats().calls);
    }
    engine::unmount();
    view::flush();
    let dom_left = dom().order().len() - 1;
    engine::deinit();
    tasks::deinit();
    let live = roc::live();
    let verdict = if r.failed { "FAILED" } else { "passed" };
    let code;
    if abandoned > 0 {
        // R14: abandoned tasks leak what their dead frames held; the amount differs
        // between builds, so it goes to stderr, out of the golden output.
        eprintln!("[host] live {live} at exit, leaked by {abandoned} abandoned task(s)");
        r.out.push_str(&format!(
            "{verdict}: {} events, law after each; live (the leak of {abandoned} abandoned task(s) allowed), tree nodes left {dom_left}\n",
            r.events
        ));
        code = if r.failed || dom_left != 0 { 1 } else { 0 };
    } else {
        r.out.push_str(&format!("{verdict}: {} events, law after each; live {live}, tree nodes left {dom_left}\n", r.events));
        code = if r.failed || live != 0 || dom_left != 0 { 1 } else { 0 };
    }
    let _ = stdout.write_all(r.out.as_bytes());
    let _ = stdout.flush();
    code
}
