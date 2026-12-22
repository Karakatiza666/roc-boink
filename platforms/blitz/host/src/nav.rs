//! The router's port `boink.nav` on the Blitz host (RT5; the web's is `platforms/web/www/router.js`).
//! Commands go in as the text `Router.push!` and the others send (`Ctx.port_send!`, `Host.call!`
//! kind 58 with the number 6); each navigation comes out as one event on the port, delivered to
//! the `<boink:port name="boink.nav">` subscriptions after the update that asked (`ui::run`):
//!
//! | Command | What the host does | Event |
//! |---|---|---|
//! | `start\nBASE\n...` | nothing (a desktop app has no base, no view transitions, one URL form) | none |
//! | `push\nURL` | a new entry after the current one; the entries after it are dropped | `push\nINDEX\nURL` |
//! | `replace\nURL` | the URL of the current entry | `replace\nINDEX\nURL` |
//! | `go\nN` | entry `at + N`; nothing past either end | `pop\nINDEX\nURL` |
//! | `load\nURL` | the system browser opens it (a desktop app has no page to load) | none |
//! | `reset\nURL0...` | the entries at the start that are the same stay, the rest are made | `pop`, `replace`, `push` |
//! | `proceed` | the held navigation, once without the leave guard | its event |
//! | `stay` | the held navigation is dropped | `stay` |
//!
//! Holding (RT11, `<boink:leave>`): the host counts the mounted leave guards by level (0 Path,
//! 1 Query, 2 Fragment; `sub_changed`). A push, replace or go that changes a part of the URL at or
//! above the finest level with a guard is not made: the event is `held\nKIND\nINDEX\nURL`, and the
//! command waits for `proceed`. Under a Fragment guard, a plain click on a fragment link (`#id`) is a
//! push too (`router.rs`), so it can be held; otherwise Blitz scrolls to the fragment itself.
//!
//! The host keeps the stack: the URL of each entry and the scroll of the page it showed. The first
//! entry is the `--route=URL` argument, else `/` (the first model reads the same argument,
//! `routes.zig`). A URL that is not the app's (another scheme or host) is for the system browser
//! (`links.rs`'s allow list), as a link to it is. Where the host moves by itself:
//!
//! - a click on an `<a href>` inside the app (`links.rs`) is a `push`, unless the click has a
//!   modifier key, is not the main button, or the link has `target` (not `_self`), `download` or
//!   `rel=external` (`note_click`);
//! - Alt+Left and Alt+Right, and the mouse buttons 4 and 5, are `go` of -1 and 1 (`gesture`);
//! - the scroll of the document: a push to another path scrolls to the top, a pop restores the
//!   position its entry had, a push or replace within a path keeps it (`take_scroll`); and after
//!   a push to another path the first `[autofocus]` element takes the focus.
//!
//! `current` is the URL of the entry (what `Ctx.current_url!` answers, and the spec step
//! `expect-current-location` reads).

use std::sync::Mutex;

struct State {
    /// The URL of each entry, and the scroll of the page it showed when it was left.
    urls: Vec<String>,
    scroll: Vec<f64>,
    at: usize,
    /// The events to deliver (`take_events`).
    events: Vec<String>,
    /// The `boink.nav` subscriptions that are mounted.
    subs: u32,
    /// What the last click on a link was (`note_click`).
    plain: bool,
    /// The scroll to apply after the app handled the last event (`take_scroll`), and whether the
    /// page changed (the focus goes to its `[autofocus]`).
    scroll_to: Option<f64>,
    new_page: bool,
    /// The mounted leave guards by level (0 Path, 1 Query, 2 Fragment), and the command a guard
    /// holds (`proceed` runs it).
    leaves: [u32; 3],
    held: Option<String>,
}

static NAV: Mutex<State> = Mutex::new(State { urls: Vec::new(), scroll: Vec::new(), at: 0, events: Vec::new(), subs: 0, plain: true, scroll_to: None, new_page: false, leaves: [0; 3], held: None });

fn nav() -> std::sync::MutexGuard<'static, State> {
    NAV.lock().unwrap_or_else(|e| e.into_inner())
}

/// The URL given by `--route=URL` among the app's arguments (one per line), else `/`.
pub fn route_of(flags: &str) -> String {
    flags.split('\n').find_map(|a| a.strip_prefix("--route=")).filter(|u| u.starts_with('/')).unwrap_or("/").to_string()
}

/// A new run of the app (`engine::start`): one entry, the route of the arguments.
pub fn init(flags: &str) {
    let mut n = nav();
    *n = State { urls: vec![route_of(flags)], scroll: vec![0.0], at: 0, events: Vec::new(), subs: 0, plain: true, scroll_to: None, new_page: false, leaves: [0; 3], held: None };
}

/// The URL of the current entry.
pub fn current() -> String {
    let n = nav();
    n.urls.get(n.at).cloned().unwrap_or_else(|| "/".to_string())
}

/// A `boink.nav` subscription or a leave guard (kind `leave`, its level the argument) was mounted
/// (`up`) or unmounted (`opdom` applies `Sub` and `Unsub`).
pub fn sub_changed(kind: &str, arg: &str, up: bool) {
    let mut n = nav();
    let count = if kind == "port" && arg == "boink.nav" {
        &mut n.subs
    } else if kind == "leave" {
        &mut n.leaves[arg.parse::<usize>().unwrap_or(0).min(2)]
    } else {
        return;
    };
    *count = if up { *count + 1 } else { count.saturating_sub(1) };
}

/// A Fragment leave guard is mounted: a fragment link is the router's push (`router.rs`).
pub fn holds_fragments() -> bool {
    let n = nav();
    n.subs > 0 && n.leaves[2] > 0
}

/// The coarsest part of the URL that a move from `from` to `to` changes: 0 the path, 1 the
/// query, 2 the fragment, 3 none.
fn part(from: &str, to: &str) -> usize {
    let page = |u: &str| u.split('#').next().unwrap_or("").to_string();
    if path_of(from) != path_of(to) {
        0
    } else if page(from) != page(to) {
        1
    } else if from != to {
        2
    } else {
        3
    }
}

/// A leave guard holds a move from the current entry to `to`: one of that part's level or a
/// finer one is mounted. The spec gate's host mutant `leave-levels-ignored` holds by any guard.
fn holds(n: &State, to: &str) -> bool {
    let p = if crate::store::mutant("leave-levels-ignored") { 0 } else { part(&n.urls[n.at], to) };
    n.leaves.iter().skip(p).any(|&c| c > 0)
}

/// An app listens to the router's events: a link inside the app is a navigation.
pub fn active() -> bool {
    nav().subs > 0
}

/// Events wait for delivery (`ui::run` delivers them to the subscriptions).
pub fn waiting() -> bool {
    !nav().events.is_empty()
}

/// The events to deliver, in order.
pub fn take_events() -> Vec<String> {
    std::mem::take(&mut nav().events)
}

/// The scroll the page has to take after the event, and whether the first `[autofocus]` takes the
/// focus (a new page).
pub fn take_scroll() -> (Option<f64>, bool) {
    let mut n = nav();
    (n.scroll_to.take(), std::mem::take(&mut n.new_page))
}

/// Where a URL goes: inside the app (its path, query and fragment), or to another place.
#[derive(Debug, PartialEq)]
pub enum Target {
    App(String),
    Out(String),
}

/// `href` as written in a command or a link, against the URL `from` of the entry it is on. A
/// path (`/a`), a query or a fragment (`?q`, `#f`) and a plain relative path (`b`, in the
/// entry's directory, with no dot segments) are the app's. A scheme (`https:`, `mailto:`,
/// `javascript:`) or a network path (`//host`) is another place.
pub fn target(from: &str, href: &str) -> Target {
    let scheme = href.split(['/', '?', '#']).next().is_some_and(|s| s.contains(':') && s.starts_with(|c: char| c.is_ascii_alphabetic()));
    if href.starts_with("//") || scheme {
        return Target::Out(href.to_string());
    }
    let from = if from.starts_with('/') { from } else { "/" };
    // A query of its own drops the entry's fragment; a fragment alone keeps its query.
    Target::App(match href.as_bytes().first() {
        Some(b'/') => href.to_string(),
        Some(b'?') => format!("{}{href}", path_of(from)),
        Some(b'#') => format!("{}{href}", from.split('#').next().unwrap_or("")),
        None => from.to_string(),
        _ => format!("{}{href}", &from[..path_of(from).rfind('/').map_or(0, |i| i + 1)]),
    })
}

fn path_of(url: &str) -> &str {
    url.split(['?', '#']).next().unwrap_or("")
}

/// A command of the port (`Router.push!` ...). `y` is the document's scroll now.
pub fn command(text: &str, y: f64) {
    run(text, y, false)
}

/// A command; `free`: the held one that `proceed` makes, past the leave guard.
fn run(text: &str, y: f64, free: bool) {
    let (verb, arg) = text.split_once('\n').unwrap_or((text, ""));
    match verb {
        "push" => push_at(arg, y, free),
        "replace" => replace(arg, free),
        "go" => {
            if let Ok(d) = arg.trim().parse::<i64>() {
                let _ = go_at(d, y, free);
            }
        }
        "load" => out(arg),
        "reset" => reset(arg, y, free),
        "proceed" => {
            let held = nav().held.take();
            if let Some(c) = held {
                run(&c, y, true);
            }
        }
        "stay" => {
            let mut n = nav();
            n.held = None;
            n.events.push("stay".to_string());
        }
        // `start` (the web's options): no effect.
        _ => {}
    }
}

/// Another place than the app: the system browser, by the rules of a link (`links.rs`).
fn out(href: &str) {
    match target(&current(), href) {
        // A URL of the app is no page to load.
        Target::App(u) => crate::links::report(format!("not loaded: {u} (a desktop app has no page to load; use Router.push!)")),
        Target::Out(u) => crate::links::open_text(&u),
    }
}

/// `Router.push!`, or a click on a link inside the app: a new entry.
pub fn push(href: &str, y: f64) {
    push_at(href, y, false)
}

fn push_at(href: &str, y: f64, free: bool) {
    let Target::App(url) = target(&current(), href) else { return out(href) };
    let mut n = nav();
    let at = n.at;
    if !free && holds(&n, &url) {
        n.held = Some(format!("push\n{url}"));
        n.events.push(format!("held\npush\n{}\n{url}", at + 1));
        return;
    }
    n.scroll[at] = y;
    let new_page = path_of(&n.urls[at]) != path_of(&url);
    n.urls.truncate(at + 1);
    n.scroll.truncate(at + 1);
    n.urls.push(url.clone());
    n.scroll.push(0.0);
    n.at = at + 1;
    let i = n.at;
    n.events.push(format!("push\n{i}\n{url}"));
    n.scroll_to = new_page.then_some(0.0);
    n.new_page = new_page;
}

fn replace(href: &str, free: bool) {
    let Target::App(url) = target(&current(), href) else { return out(href) };
    let mut n = nav();
    let at = n.at;
    if !free && holds(&n, &url) {
        n.held = Some(format!("replace\n{url}"));
        n.events.push(format!("held\nreplace\n{at}\n{url}"));
        return;
    }
    n.urls[at] = url.clone();
    n.events.push(format!("replace\n{at}\n{url}"));
}

/// `Router.reset!`, as nav.zig `resetTo`: the entries at the start that are the same stay, then a
/// pop, a replace and the pushes up to the last URL.
fn reset(list: &str, y: f64, free: bool) {
    let urls: Vec<String> = list.split('\n').filter(|u| !u.is_empty()).filter_map(|u| match target("/", u) {
        Target::App(u) => Some(u),
        Target::Out(_) => None,
    }).collect();
    let Some(last) = urls.last().cloned() else { return };
    let (old, same) = {
        let n = nav();
        let old = n.at + 1;
        let same = n.urls.iter().take(old).zip(&urls).take_while(|(a, b)| a == b).count();
        (old, same)
    };
    if !free && !(same == old && same == urls.len()) {
        let mut n = nav();
        if holds(&n, &last) {
            let kind = if same == urls.len() { "pop" } else { "replace" };
            n.held = Some(format!("reset\n{list}"));
            n.events.push(format!("held\n{kind}\n{}\n{last}", urls.len() - 1));
            return;
        }
    }
    let keep = same.min(urls.len() - 1);
    if old - 1 > keep {
        go_at(keep as i64 - (old - 1) as i64, y, true);
    }
    for (i, url) in urls.iter().enumerate().skip(same) {
        if i == same && i < old {
            replace(url, true);
        } else {
            push_at(url, y, true);
        }
    }
    // The forward entries go.
    let mut n = nav();
    let end = n.at + 1;
    n.urls.truncate(end);
    n.scroll.truncate(end);
}

/// `Router.go!` and the back and forward gestures: entry `at + d`, nothing past either end. A
/// move a leave guard holds is `held` (true: there is an event).
pub fn go(d: i64, y: f64) -> bool {
    go_at(d, y, false)
}

fn go_at(d: i64, y: f64, free: bool) -> bool {
    let mut n = nav();
    let to = n.at as i64 + d;
    // The spec gate's host mutant: Back and Forward move nothing.
    if d == 0 || to < 0 || to as usize >= n.urls.len() || crate::store::mutant("nav-go-ignored") {
        return false;
    }
    let (from, to) = (n.at, to as usize);
    if !free && holds(&n, &n.urls[to]) {
        let url = n.urls[to].clone();
        n.held = Some(format!("go\n{d}"));
        n.events.push(format!("held\npop\n{to}\n{url}"));
        return true;
    }
    n.scroll[from] = y;
    let new_page = path_of(&n.urls[from]) != path_of(&n.urls[to]);
    n.at = to;
    let url = n.urls[to].clone();
    n.events.push(format!("pop\n{to}\n{url}"));
    n.scroll_to = Some(n.scroll[to]);
    n.new_page = new_page;
    true
}

/// A click on a link: whether the app takes it (`note_click`, read by `take_plain`).
pub fn note_click(plain: bool) {
    nav().plain = plain;
}

/// Whether the click that opened a link is one the app takes, for this click only.
pub fn take_plain() -> bool {
    std::mem::replace(&mut nav().plain, true)
}

/// A key or button that goes back or forward: Alt+Left and Alt+Right, the mouse buttons 4 and 5.
pub fn gesture(ev: &blitz_traits::events::UiEvent) -> Option<i64> {
    use blitz_traits::events::{MouseEventButton, UiEvent};
    use keyboard_types::{Key, Modifiers, NamedKey};
    match ev {
        UiEvent::KeyDown(k) if k.modifiers == Modifiers::ALT => match k.key {
            Key::Named(NamedKey::ArrowLeft) => Some(-1),
            Key::Named(NamedKey::ArrowRight) => Some(1),
            _ => None,
        },
        UiEvent::PointerDown(p) => match p.button {
            MouseEventButton::Fourth => Some(-1),
            MouseEventButton::Fifth => Some(1),
            _ => None,
        },
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn urls_are_the_apps_or_another_place() {
        let app = |u: &str| Target::App(u.to_string());
        assert_eq!(target("/a/b?x=1", "/c?y=2#z"), app("/c?y=2#z"));
        assert_eq!(target("/a/b?x=1", "?y=2"), app("/a/b?y=2"));
        assert_eq!(target("/a/b?x=1#h", "#f"), app("/a/b?x=1#f"));
        assert_eq!(target("/a/b", "c"), app("/a/c"));
        assert_eq!(target("/a/b/", "c/d?x#y"), app("/a/b/c/d?x#y"));
        assert_eq!(target("/a/b", ""), app("/a/b"));
        assert_eq!(target("/", "x:y"), Target::Out("x:y".into()));
        assert_eq!(target("/", "/p?q=a:b"), app("/p?q=a:b"));
        assert_eq!(target("/a", "https://x.example/p"), Target::Out("https://x.example/p".into()));
        assert_eq!(target("/a", "//x.example/p"), Target::Out("//x.example/p".into()));
        assert_eq!(target("/a", "mailto:a@b.c"), Target::Out("mailto:a@b.c".into()));
        assert_eq!(target("/a", "javascript:go()"), Target::Out("javascript:go()".into()));
        assert_eq!(route_of("--x\n--route=/p/3?q=1"), "/p/3?q=1");
        assert_eq!(route_of("--route=nope"), "/");
        assert_eq!(route_of(""), "/");
    }

    #[test]
    fn the_stack_moves_as_the_router_says() {
        init("--route=/a");
        assert!(!waiting() && current() == "/a");
        command("push\n/b?x=1", 40.0);
        command("push\n/b?x=2", 5.0);
        command("replace\n/c", 0.0);
        assert_eq!(take_events(), ["push\n1\n/b?x=1", "push\n2\n/b?x=2", "replace\n2\n/c"]);
        assert_eq!(take_scroll(), (None, false), "the last push stayed on the path");
        command("go\n-2", 70.0);
        assert_eq!((current(), take_scroll()), ("/a".to_string(), (Some(40.0), true)), "the entry's scroll comes back");
        assert!(!go(-1, 0.0) && !go(3, 0.0));
        assert_eq!(take_events(), ["pop\n0\n/a"], "past either end: nothing");
        assert!(go(1, 0.0));
        assert_eq!(take_scroll(), (Some(5.0), true));
        command("push\n/d", 0.0);
        assert!(!go(1, 0.0));
        assert_eq!(take_events().last().map(String::as_str), Some("push\n2\n/d"), "a push drops the entries after it");
        a_leave_guard_holds_by_level();
    }

    // RT11 (one test with the stack's: the state is the process's): the guards hold by level.
    fn a_leave_guard_holds_by_level() {
        // No `boink.nav` subscription: `active()` stays false for the links tests that run alongside.
        init("--route=/a?x=1#f");
        sub_changed("leave", "0", true);
        command("push\n/a?x=2", 0.0);
        command("push\n/a?x=1#g", 0.0);
        assert_eq!(take_events(), ["push\n1\n/a?x=2", "push\n2\n/a?x=1#g"], "a Path guard holds no query or fragment move");
        command("push\n/b", 0.0);
        assert_eq!((take_events(), current()), (vec!["held\npush\n3\n/b".to_string()], "/a?x=1#g".to_string()), "a path move is held");
        command("stay", 0.0);
        assert_eq!(take_events(), ["stay"]);
        command("proceed", 0.0);
        assert!(take_events().is_empty(), "nothing is held after stay");
        sub_changed("leave", "2", true);
        assert!(go(-1, 0.0));
        assert_eq!((take_events(), current()), (vec!["held\npop\n1\n/a?x=2".to_string()], "/a?x=1#g".to_string()), "a Fragment guard holds a query Back");
        command("proceed", 0.0);
        assert_eq!((take_events(), current()), (vec!["pop\n1\n/a?x=2".to_string()], "/a?x=2".to_string()), "proceed makes it once");
        command("replace\n/a?x=2#h", 0.0);
        assert_eq!(take_events(), ["held\nreplace\n1\n/a?x=2#h"]);
        sub_changed("leave", "2", false);
        sub_changed("leave", "0", false);
        command("proceed", 0.0);
        command("push\n/c", 0.0);
        assert_eq!(take_events(), ["replace\n1\n/a?x=2#h", "push\n2\n/c"], "no guard: nothing is held");
        assert!(holds_fragments() == false);
    }

    #[test]
    fn a_gesture_is_back_or_forward() {
        use blitz_traits::events::{BlitzKeyEvent, BlitzPointerEvent, BlitzPointerId, KeyState, MouseEventButton, MouseEventButtons, PointerCoords, UiEvent};
        use keyboard_types::{Code, Key, Location, Modifiers, NamedKey};
        let key = |k: NamedKey, m: Modifiers| {
            UiEvent::KeyDown(BlitzKeyEvent { key: Key::Named(k), code: Code::Unidentified, modifiers: m, location: Location::Standard, is_auto_repeating: false, is_composing: false, state: KeyState::Pressed, text: None })
        };
        let button = |b: MouseEventButton| {
            UiEvent::PointerDown(BlitzPointerEvent {
                id: BlitzPointerId::Mouse,
                is_primary: true,
                coords: PointerCoords { page_x: 0.0, page_y: 0.0, screen_x: 0.0, screen_y: 0.0, client_x: 0.0, client_y: 0.0 },
                button: b,
                buttons: MouseEventButtons::empty(),
                mods: Modifiers::empty(),
                details: Default::default(),
                element: Default::default(),
                active_pointers: Default::default(),
            })
        };
        assert_eq!(gesture(&key(NamedKey::ArrowLeft, Modifiers::ALT)), Some(-1));
        assert_eq!(gesture(&key(NamedKey::ArrowRight, Modifiers::ALT)), Some(1));
        assert_eq!(gesture(&key(NamedKey::ArrowLeft, Modifiers::empty())), None, "no Alt: the caret moves");
        assert_eq!(gesture(&key(NamedKey::ArrowLeft, Modifiers::ALT | Modifiers::SHIFT)), None);
        assert_eq!((gesture(&button(MouseEventButton::Fourth)), gesture(&button(MouseEventButton::Fifth))), (Some(-1), Some(1)));
        assert_eq!(gesture(&button(MouseEventButton::Main)), None);
    }
}
