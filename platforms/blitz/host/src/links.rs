//! Links (`<a href>`; DF5): the one place that decides what a click on a link does (Enter on a
//! focused link is a click: LK1, Blitz patch 0055). Blitz
//! resolves the `href` against the document's base URL with the `url` crate and, when no
//! handler prevented the click's default, hands the parsed URL to the document's
//! `NavigationProvider`; a link to a fragment of the document scrolls there inside Blitz. A
//! form's submit never comes here (the router prevents its default).
//!
//! - **http, https, mailto**: the OS opener gets the URL as the parser wrote it
//!   (`hostio::desktop::open_link`). The scheme is the parsed one, so its case, the controls
//!   and spaces before it and the tabs and newlines in it are gone, as in a browser.
//! - **Any other scheme**: refused, with one log line. Any registered scheme can start a
//!   program (`file:`, `smb:`, `ms-*:`, an app's own), so it is an allow list.
//! - **An `href` the URL parser refuses** (`https://`, `https://a b/`): one log line, with the
//!   `href` as written (Blitz patch 0069 calls `unparsable_link`).
//! - **A URL inside the app** (`/about`: the base URL's scheme, `asset:`): with an app that
//!   listens to the router's port (`<boink:port name="boink.nav">`), a plain click is a `push` of
//!   that URL (`nav.rs`); otherwise the app has no page to go to: one log line, and a desktop app
//!   changes its model in `on_click`.
//!
//! The allow list is for links only: `Desktop.open!` (`hostio::desktop`) takes any scheme, as
//! the app's code chose the target. hostlib/test/urls.txt has the spellings the tests read.

use blitz_traits::navigation::{NavigationOptions, NavigationProvider};
use blitz_traits::net::Url;

/// The schemes a link opens.
const OPENS: [&str; 3] = ["http", "https", "mailto"];

pub struct Links;

impl NavigationProvider for Links {
    fn navigate_to(&self, o: NavigationOptions) {
        follow(&o.url);
    }

    fn unparsable_link(&self, href: &str) {
        if crate::store::mutant("links-unparsable-silent") {
            return;
        }
        report(format!("link not opened: {} (the address could not be parsed)", written(href)));
    }
}

fn follow(url: &Url) {
    let scheme = url.scheme();
    // A link inside the app is a navigation of the router's port (RT5), when the click is a plain
    // one and the app listens to `boink.nav`. A fragment of the page is Blitz's own scroll.
    if scheme == "asset" && crate::nav::active() && !crate::store::mutant("nav-links-not-taken") {
        if !crate::nav::take_plain() {
            report(format!("link not opened: {} (a link with a modifier key, a target, download or rel=external has no other window to open in)", shown(url.as_str())));
            return;
        }
        let mut href = url.path().to_string();
        if let Some(q) = url.query() {
            href.push('?');
            href.push_str(q);
        }
        if let Some(f) = url.fragment() {
            href.push('#');
            href.push_str(f);
        }
        crate::nav::push(&href, crate::ui::scroll_y());
        return;
    }
    if OPENS.contains(&scheme) || crate::store::mutant("links-any-scheme") {
        crate::hostio::desktop::open_link(url.as_str());
    } else if scheme == "asset" {
        let path = url.as_str().strip_prefix("asset://").filter(|p| p.starts_with('/')).unwrap_or(url.as_str());
        report(format!("link not opened: {} (the app has no page of that address: change the model in on_click)", shown(path)));
    } else {
        report(format!("link not opened: {} (only http, https and mailto links open)", shown(url.as_str())));
    }
}

/// A URL that is not the app's, from `Router.push!` or `Router.load!` (RT5): opened as a link to it
/// is.
pub fn open_text(href: &str) {
    match Url::parse(href) {
        Ok(url) => follow(&url),
        Err(_) => report(format!("link not opened: {} (the address could not be parsed)", written(href))),
    }
}

/// A URL in a log line: the first 200 bytes (a `data:` URL may be long). A parsed URL is
/// ASCII with no control character, so it is one line and every cut is at a character.
fn shown(url: &str) -> String {
    match url.get(..200) {
        Some(cut) if url.len() > 200 => format!("{cut}..."),
        _ => url.to_string(),
    }
}

/// An `href` as written, in a log line: the first 200 characters, a control character as its
/// escape (the line stays one line).
fn written(href: &str) -> String {
    let mut out: String = href.chars().take(200).flat_map(|c| if c.is_control() { c.escape_default().collect::<Vec<_>>() } else { vec![c] }).collect();
    if href.chars().nth(200).is_some() {
        out.push_str("...");
    }
    out
}

/// One log line, which a spec can check (`expect link LINE`, `expect log LINE`).
pub fn report(line: String) {
    eprintln!("[host] {line}");
    #[cfg(any(test, feature = "spec"))]
    testing::REPORTS.with_borrow_mut(|r| r.push(line));
}

/// Test-only (unit tests and the spec host): what was reported, and the tools started, which
/// there are recorded and never run (`hostio::desktop`).
#[cfg(any(test, feature = "spec"))]
pub mod testing {
    use std::cell::RefCell;

    thread_local! {
        pub static REPORTS: RefCell<Vec<String>> = const { RefCell::new(Vec::new()) };
        pub static STARTED: RefCell<Vec<Vec<String>>> = const { RefCell::new(Vec::new()) };
    }

    /// `expect opened ARG...` and `expect link LINE` (`expect log LINE` for a line that is not
    /// a link's) of a spec (`host` lines; the words after `expect`): the tools started or the
    /// lines reported since the last such check are exactly the one given, or none. None: another expectation.
    pub fn check(w: &[String]) -> Option<Result<(), String>> {
        let want = &w[1..];
        let same = |got: Vec<Vec<String>>, what: &str| {
            let ok = if want.is_empty() { got.is_empty() } else { got == [want] };
            if ok { Ok(()) } else { Err(format!("{what} {got:?}, expected {want:?}")) }
        };
        match w[0].as_str() {
            "opened" => Some(same(STARTED.take(), "started")),
            "link" | "log" => Some(same(REPORTS.take().into_iter().map(|l| vec![l]).collect(), "reported")),
            _ => None,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::testing::{REPORTS, STARTED};
    use crate::blitzview::BlitzView;
    use crate::fonts::Fonts;
    use crate::shell::HostShell;
    use blitz_dom::{EventDriver, LocalName, NodeId, NoopEventHandler, QualName, ns};
    use blitz_traits::events::{
        BlitzKeyEvent, BlitzPointerEvent, BlitzPointerId, DomEvent, DomEventData, EventDispatchSource, KeyState, MouseEventButton, MouseEventButtons, PointerCoords, UiEvent,
    };
    use keyboard_types::{Code, Key, Location, Modifiers, NamedKey};

    /// A host document with one link, and the link.
    fn page() -> (BlitzView, NodeId) {
        let mut v = BlitzView::new(HostShell::new(), 320, 200, 1.0, Fonts::Bundled);
        let body = v.body;
        let mut m = v.doc.mutate();
        let a = m.create_element(QualName::new(None, ns!(html), LocalName::from("a")), Vec::new());
        m.append_children(body, &[a]);
        drop(m);
        (v, a)
    }

    /// Click the link with this `href`: the arguments of the tools started, the lines reported.
    fn click(v: &mut BlitzView, a: NodeId, href: &str) -> (Vec<Vec<String>>, Vec<String>) {
        v.doc.mutate().set_attribute(a, QualName::new(None, ns!(), LocalName::from("href")), href);
        let click = BlitzPointerEvent {
            id: BlitzPointerId::Mouse,
            is_primary: true,
            coords: PointerCoords { page_x: 0.0, page_y: 0.0, screen_x: 0.0, screen_y: 0.0, client_x: 0.0, client_y: 0.0 },
            button: MouseEventButton::Main,
            buttons: MouseEventButtons::empty(),
            mods: Modifiers::empty(),
            details: Default::default(),
            element: Default::default(),
            active_pointers: Default::default(),
        };
        EventDriver::new(&mut v.doc, NoopEventHandler).handle_dom_event(DomEvent::new(a, DomEventData::Click(click), EventDispatchSource::UserAgent));
        (STARTED.take(), REPORTS.take())
    }

    /// Enter pressed on the focused link with this `href`, its keydown sent once per item of
    /// `downs` (an auto-repeat or not): as `click`.
    fn enter(v: &mut BlitzView, a: NodeId, href: &str, downs: &[bool]) -> (Vec<Vec<String>>, Vec<String>) {
        v.doc.mutate().set_attribute(a, QualName::new(None, ns!(), LocalName::from("href")), href);
        v.resolve();
        v.doc.set_focus_to(a);
        assert_eq!(v.doc.get_focussed_node_id(), Some(a));
        let key = |state, repeat| BlitzKeyEvent {
            key: Key::Named(NamedKey::Enter),
            code: Code::Enter,
            modifiers: Modifiers::empty(),
            location: Location::Standard,
            is_auto_repeating: repeat,
            is_composing: false,
            state,
            text: None,
        };
        let mut driver = EventDriver::new(&mut v.doc, NoopEventHandler);
        for &repeat in downs {
            driver.handle_ui_event(UiEvent::KeyDown(key(KeyState::Pressed, repeat)));
        }
        driver.handle_ui_event(UiEvent::KeyUp(key(KeyState::Released, false)));
        (STARTED.take(), REPORTS.take())
    }

    fn opened(url: &str) -> (Vec<Vec<String>>, Vec<String>) {
        (vec![vec!["xdg-open".to_string(), url.to_string()]], Vec::new())
    }

    fn refused(r: &(Vec<Vec<String>>, Vec<String>)) -> bool {
        r.0.is_empty() && r.1.len() == 1 && r.1[0].starts_with("link not opened: ") && !r.1[0].contains('\n')
    }

    fn decode(v: &str) -> String {
        let b = v.as_bytes();
        let mut out = Vec::new();
        let mut i = 0;
        while i < b.len() {
            if b[i] == b'%' {
                out.push(u8::from_str_radix(&v[i + 1..i + 3], 16).unwrap());
                i += 3;
            } else {
                out.push(b[i]);
                i += 1;
            }
        }
        String::from_utf8(out).unwrap()
    }

    /// The rows of hostlib/test/urls.txt that have a URL: (refuse, name, value). Not the lines of
    /// another WANT (on an element with a tag), nor those of an event handler, whose value is no URL.
    fn rows() -> Vec<(bool, String, String)> {
        let text = include_str!("../../../../hostlib/test/urls.txt");
        let row = |l: &str| {
            let mut f = l.splitn(3, ' ');
            (f.next() == Some("refuse"), f.next().unwrap().to_string(), decode(f.next().unwrap_or("")))
        };
        let handler = |name: &str| name.len() > 2 && name[..2].eq_ignore_ascii_case("on") && name.as_bytes()[2].is_ascii_alphabetic();
        text.lines().filter(|l| l.starts_with("refuse ") || l.starts_with("keep ")).map(row).filter(|(_, name, _)| !handler(name)).collect()
    }

    /// `v`'s spelling of `javascript:` with the letters of `scheme`: its case, and the
    /// characters before, between and after the letters, at the same places.
    fn respell(v: &str, scheme: &str) -> String {
        let (head, tail) = v.split_once(':').unwrap();
        let mut left = scheme.chars();
        let mut out = String::new();
        for c in head.chars() {
            if !c.is_ascii_alphabetic() {
                out.push(c);
            } else if let Some(n) = left.next() {
                out.push(if c.is_ascii_uppercase() { n.to_ascii_uppercase() } else { n });
            }
        }
        out.extend(left);
        format!("{out}:{tail}")
    }

    #[test]
    fn the_schemes_that_open() {
        let (mut v, a) = page();
        for (href, url) in [
            ("http://a.example/p?q=1#f", "http://a.example/p?q=1#f"),
            ("https://a.example", "https://a.example/"),
            ("mailto:ada@a.example?subject=a b", "mailto:ada@a.example?subject=a%20b"),
            ("https://a.example/$(touch x);`touch y`", "https://a.example/$(touch%20x);%60touch%20y%60"),
            ("https:-x", "https://-x/"),
            ("mailto:--help", "mailto:--help"),
        ] {
            assert_eq!(click(&mut v, a, href), opened(url), "{href}");
        }
    }

    #[test]
    fn every_other_scheme_is_refused() {
        let (mut v, a) = page();
        for href in [
            "file:///etc/hostname", "javascript:a", "vbscript:a", "data:text/html,a", "blob:https://a.example/x", "about:blank", "view-source:https://a.example/", "ftp://a.example/",
            "sftp://a.example/", "smb://host/share", "ms-settings:display", "ms-msdt:/id", "search-ms:query=a", "tel:1", "sms:1", "ssh://host", "ws://a.example/", "wss://a.example/", "my-app+x.y:run",
            "httpx://a.example/", "xhttp://a.example/", "mailtos:a", "apt:vim", "steam://run/1", "asset:a.png", "asset:///a.png", "/about", "about", "?x=1", "--help", "-x", "javascript%3Aa",
            "//a.example/x", "\u{a0}https://a.example/", "\u{2028}https://a.example/", "ht\u{0}tps://a.example/", "https\u{ff1a}//a.example/", "ht tps://a.example/",
        ] {
            let r = click(&mut v, a, href);
            assert!(refused(&r), "{href:?}: {r:?}");
        }
        let long = click(&mut v, a, &format!("data:text/html,{}", "a".repeat(5000)));
        assert!(refused(&long) && long.1[0].len() < 300, "{long:?}");
        // A fragment of the document scrolls there; a link with no href does nothing.
        for href in ["#end", "#", "#javascript:a"] {
            assert_eq!(click(&mut v, a, href), (vec![], vec![]), "{href:?}");
        }
        // A URL the parser refuses goes nowhere, with one line that says so (LK2).
        for (href, shown) in [("https://", "https://"), ("https://a b/", "https://a b/"), ("http://[::1", "http://[::1"), ("https://a\u{1}\u{7f}b:99999999/", "https://a\\u{1}\\u{7f}b:99999999/")] {
            let line = format!("link not opened: {shown} (the address could not be parsed)");
            assert_eq!(click(&mut v, a, href), (vec![], vec![line]), "{href:?}");
        }
        let long = click(&mut v, a, &format!("https://{}", "a ".repeat(500)));
        assert!(long.0.is_empty() && long.1.len() == 1 && long.1[0].len() < 300 && long.1[0].contains("could not be parsed"), "{long:?}");
    }

    /// The spellings of hostlib/test/urls.txt: each `refuse` value is refused, and spells
    /// every other scheme too, which opens or not by the scheme alone. Of the `keep` values
    /// (what a page keeps) only the https and the mailto one open.
    #[test]
    fn the_spellings_of_the_table() {
        let (mut v, a) = page();
        let rows = rows();
        let (mut refuse, mut keep) = (0, Vec::new());
        for (no, name, value) in &rows {
            if *no {
                refuse += 1;
                let r = click(&mut v, a, value);
                assert!(refused(&r), "{value:?}: {r:?}");
                for (scheme, url) in [("http", "http://a/"), ("https", "https://a/"), ("mailto", "mailto:a")] {
                    let tail = value.split_once(':').unwrap().1;
                    let href = respell(value, scheme);
                    let unparsed = vec![format!("link not opened: {} (the address could not be parsed)", super::written(&href))];
                    let want = if tail.is_empty() && scheme != "mailto" { (vec![], unparsed) } else { opened(if tail.is_empty() { "mailto:" } else { url }) };
                    assert_eq!(click(&mut v, a, &href), want, "{href:?}");
                }
                for scheme in ["file", "smb", "tel", "vbscript", "data", "ms-settings", "my-app"] {
                    let href = respell(value, scheme);
                    let r = click(&mut v, a, &href);
                    assert!(refused(&r), "{href:?}: {r:?}");
                }
            } else if name == "href" {
                let (started, _) = click(&mut v, a, value);
                keep.extend(started.into_iter().map(|c| c[1].clone()));
            }
        }
        assert!(refuse > 25 && rows.len() > 60, "the table was read");
        assert_eq!(keep, ["https://a.example/javascript:a", "mailto:a@a.example"]);
    }

    /// LK1: Enter on the focused link is a click on it, once while the key is held.
    #[test]
    fn enter_is_a_click() {
        let (mut v, a) = page();
        for (href, url) in [("http://a.example/p?q=1#f", "http://a.example/p?q=1#f"), ("https://a.example", "https://a.example/"), ("mailto:--help", "mailto:--help")] {
            assert_eq!(enter(&mut v, a, href, &[false]), opened(url), "{href}");
        }
        for href in ["file:///etc/hostname", "javascript:a", "ms-settings:display", "/about", "", "--help", "#end", "https://"] {
            let entered = enter(&mut v, a, href, &[false]);
            assert_eq!(entered, click(&mut v, a, href), "{href:?}");
            assert!(entered.0.is_empty(), "{href:?}: {entered:?}");
        }
        assert_eq!(enter(&mut v, a, "https://a.example", &[false, true, true, true]), opened("https://a.example/"), "held");
        assert_eq!(enter(&mut v, a, "https://a.example", &[true, true]), (vec![], vec![]), "held since before the focus came");
        let twice = enter(&mut v, a, "https://a.example", &[false, false]);
        assert_eq!(twice.0.len(), 2, "{twice:?}");
    }

    /// The respelling itself: the table's letters, case and other characters.
    #[test]
    fn respelled() {
        assert_eq!(respell(" JaVaScRiPt:a", "tel"), " TeL:a");
        assert_eq!(respell("java\tscript:a", "https"), "http\ts:a");
        assert_eq!(respell("javascript:", "ms-settings"), "ms-settings:");
    }
}
