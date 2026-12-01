//! The headless driver of milestone M0 (docs/gpu/blitz-design.md 11): start the app,
//! apply the op buffer to the text DOM (`opdom`), run a test script, check the render
//! law after every engine call, and check that no Roc allocation is live at exit.
//!
//! ```text
//! app [--boink-script FILE] [--boink-check] [ARGS...]
//! ```
//!
//! ARGS (joined by newlines) are the flags `init!` gets. Without a script the app
//! starts, prints its DOM, and exits (there is no window before M2). Script lines
//! (the vocabulary of the DVUI scripts, a subset; `#` starts a comment):
//!
//! ```text
//! click SEL              a click event at the first element matching SEL
//! input SEL TEXT         an input event with TEXT as the value
//! event SEL NAME TEXT    an event NAME with data TEXT (`change` of a checkbox: "true")
//! expect text SEL TEXT   the text content of SEL
//! expect attr SEL NAME TEXT
//! expect count SEL N     the number of elements matching SEL
//! expect model TEXT      the model (`Str.inspect`)
//! expect dom TEXT        the DOM in canonical form
//! expect law             the render law now (it is also checked after every step)
//! dump dom               print the DOM
//! ```
//!
//! SEL: compounds of `tag`, `#id`, `.class`, `[name=value]`; several (descendants) in
//! single quotes: `'li[data-id=i1] .remove'`. TEXT may be in double quotes. Every step prints
//! the ops it caused. Steps are limited (`MAX_STEPS`, `MAX_SECONDS`). Exit status 1
//! when an expectation, the render law or the leak check failed.

use crate::engine;
use crate::opdom::Dom;
use crate::roc;
use crate::tasks;
use crate::view;
use std::io::Write;
use std::time::{Duration, Instant};

const MAX_STEPS: usize = 10_000;
const MAX_SECONDS: u64 = 60;

struct Run {
    failures: usize,
    out: std::io::StdoutLock<'static>,
}

impl Run {
    fn say(&mut self, line: &str) {
        let _ = writeln!(self.out, "{line}");
    }

    fn fail(&mut self, msg: &str) {
        self.failures += 1;
        self.say(&format!("FAIL {msg}"));
        eprintln!("[host] FAIL {msg}");
    }

    /// Apply the ops of the last engine call, print them, check the render law and
    /// print the convention report.
    fn settle(&mut self) {
        tasks::after_event();
        view::flush();
        for line in std::mem::take(&mut view::v().op_lines) {
            self.say(&line);
        }
        for line in engine::check_report() {
            self.say(&format!("  check: {line}"));
        }
        self.law();
    }

    fn law(&mut self) {
        if let Some((got, want)) = view::law() {
            self.fail(&format!("render law: the DOM is {got:?}, the static render is {want:?}"));
        }
    }

    /// Dispatch `event` at the element of `sel` with `data`, as `runtime.js` does:
    /// the handlers from the target up, each followed by applying its ops.
    fn event(&mut self, sel: &str, event: &str, data: &str) {
        let Some(target) = dom().query(sel) else {
            self.fail(&format!("no element matches {sel:?}"));
            return;
        };
        let found = dom().handlers_for(target, event, true);
        if found.is_empty() {
            self.say(&format!("  (no {event} handler at {sel})"));
        }
        for (block, handler) in found {
            if !engine::dispatch(block, handler, data) {
                self.say(&format!("  (block {block} is gone)"));
            }
            self.settle();
        }
    }

    fn step(&mut self, line: &str) {
        let (cmd, rest) = split_word(line);
        match cmd {
            "click" => self.event(split_sel(rest).0, "click", ""),
            "input" => {
                let (sel, text) = split_sel(rest);
                self.event(sel, "input", &unquote(text));
            }
            "event" => {
                let (sel, rest) = split_sel(rest);
                let (name, text) = split_word(rest);
                self.event(sel, name, &unquote(text));
            }
            "expect" => self.expect(rest),
            "dump" => match rest.trim() {
                "dom" => {
                    let d = dom().canon(dom().root);
                    self.say(&format!("  dom {d:?}"));
                }
                other => self.fail(&format!("unknown dump {other:?}")),
            },
            _ => self.fail(&format!("unknown step {line:?}")),
        }
    }

    fn expect(&mut self, rest: &str) {
        let (what, rest) = split_word(rest);
        match what {
            "text" => {
                let (sel, text) = split_sel(rest);
                let want = unquote(text);
                match dom().query(sel) {
                    Some(n) => {
                        let got = dom().text_content(n);
                        if got != want {
                            self.fail(&format!("text of {sel}: {got:?}, expected {want:?}"));
                        }
                    }
                    None => self.fail(&format!("no element matches {sel:?}")),
                }
            }
            "attr" => {
                let (sel, rest) = split_sel(rest);
                let (name, text) = split_word(rest);
                let want = unquote(text);
                let got = dom().query(sel).and_then(|n| dom().attr(n, name));
                if got.as_deref() != Some(want.as_str()) {
                    self.fail(&format!("attribute {name} of {sel}: {got:?}, expected {want:?}"));
                }
            }
            "count" => {
                let (sel, n) = split_sel(rest);
                let got = dom().query_all(sel).len();
                if n.trim().parse::<usize>().ok() != Some(got) {
                    self.fail(&format!("count of {sel}: {got}, expected {}", n.trim()));
                }
            }
            "model" => {
                let want = unquote(rest);
                let got = engine::inspect();
                if got != want {
                    self.fail(&format!("model: {got:?}, expected {want:?}"));
                }
            }
            "dom" => {
                let want = unquote(rest);
                let got = dom().canon(dom().root);
                if got != want {
                    self.fail(&format!("dom: {got:?}, expected {want:?}"));
                }
            }
            "law" => self.law(),
            other => self.fail(&format!("unknown expectation {other:?}")),
        }
    }
}

fn dom() -> &'static mut Dom {
    &mut view::v().dom
}

/// A selector: one word, or several in single quotes (`'li .name'`).
fn split_sel(s: &str) -> (&str, &str) {
    let s = s.trim_start();
    if let Some(rest) = s.strip_prefix('\'') {
        if let Some(end) = rest.find('\'') {
            return (&rest[..end], rest[end + 1..].trim_start());
        }
    }
    split_word(s)
}

fn split_word(s: &str) -> (&str, &str) {
    let s = s.trim_start();
    match s.find(char::is_whitespace) {
        Some(i) => (&s[..i], s[i..].trim_start()),
        None => (s, ""),
    }
}

/// TEXT, without surrounding double quotes; `\"` and `\\` inside quotes.
fn unquote(s: &str) -> String {
    let s = s.trim();
    if s.len() >= 2 && s.starts_with('"') && s.ends_with('"') {
        s[1..s.len() - 1].replace("\\\"", "\"").replace("\\\\", "\\")
    } else {
        s.to_string()
    }
}

pub fn run(args: Vec<String>) -> i32 {
    let mut script = None;
    let mut check = false;
    let mut flags = Vec::new();
    let mut it = args.into_iter().skip(1);
    while let Some(a) = it.next() {
        match a.as_str() {
            "--boink-script" => script = it.next(),
            "--boink-check" => check = true,
            _ => flags.push(a),
        }
    }
    let steps = match &script {
        Some(path) => match std::fs::read_to_string(path) {
            Ok(s) => Some(s),
            Err(e) => {
                eprintln!("[host] cannot read the script {path}: {e}");
                return 2;
            }
        },
        None => None,
    };

    engine::init(check);
    view::v().print_ops = true;
    let mut r = Run { failures: 0, out: std::io::stdout().lock() };
    r.say("> start");
    engine::start(&flags.join("\n"));
    r.settle();
    let deadline = Instant::now() + Duration::from_secs(MAX_SECONDS);
    match steps {
        Some(text) => {
            let mut n = 0;
            for line in text.lines() {
                let line = line.trim();
                if line.is_empty() || line.starts_with('#') {
                    continue;
                }
                n += 1;
                if n > MAX_STEPS || Instant::now() > deadline {
                    r.fail(&format!("the script is over its limit ({MAX_STEPS} steps, {MAX_SECONDS} s)"));
                    break;
                }
                r.say(&format!("> {line}"));
                r.step(line);
            }
        }
        None => {
            let d = dom().canon(dom().root);
            r.say(&format!("  dom {d:?}"));
            eprintln!("[host] --boink-headless: the text DOM only, no window");
        }
    }

    let Run { failures, mut out } = r;
    let blocks = engine::live_blocks();
    let mut failures = failures;
    if !tasks::shutdown() {
        let _ = writeln!(out, "FAIL tasks left at exit");
        failures += 1;
    }
    engine::deinit();
    tasks::deinit();
    let live = roc::live();
    let _ = writeln!(out, "> exit: blocks {blocks}, live Roc allocations after deinit {live}");
    let mut failed = failures;
    if live != 0 {
        let _ = writeln!(out, "FAIL live Roc allocations at exit: {live}");
        failed += 1;
    }
    if roc::EXPECTS_FAILED.load(std::sync::atomic::Ordering::Relaxed) > 0 {
        failed += 1;
    }
    let _ = out.flush();
    if failed > 0 { 1 } else { 0 }
}
