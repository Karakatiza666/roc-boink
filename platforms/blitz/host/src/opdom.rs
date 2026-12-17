//! A small text DOM that applies the engine's op buffer, for headless tests of the
//! engine and the render law with no renderer (milestone M0; the Blitz applier of M2
//! applies the same ops to `blitz-dom`). It is a port of `runtime.js`'s `apply` and
//! `build` (platforms/web/www/runtime.js): templates are built from their HTML by the
//! host's one reader of the engine's grammar (`fragment::build`, the one the Blitz applier
//! uses too: no parser rules, the same names and namespaces), once per namespace they are
//! cloned into, cloned per block, and nodes are addressed by handle; handle refs are template
//! paths, walked with `fragment::resolve` (a ref that names no node is a fatal error with the
//! template id). `canon` is runtime.js's canonical form for the render law.
//!
//! LEAVE (docs/ANIMATION_DESIGN.md 4.2): the nodes of a leaving block stay until the
//! engine removes them; `canon` skips them, as `runtime.js` does. This DOM plays no
//! phases. It gets every op, also when a Blitz document plays them, so it gets the
//! REVIVE ops (4.4) too: a REVIVE takes away the mark of its own leave only, as a top
//! node can be in the ranges of two leaves (an item that leaves in a part that leaves).

use crate::engine::{NONE, Op};
use crate::fragment::{self, AttrName, Ns, Sink};
use std::collections::HashMap;

#[derive(Clone, Debug)]
pub enum Kind {
    Fragment,
    /// `tag` and the attribute names after the tree rules (`fragment::element_name`,
    /// `fragment::attr_name`; an xlink attribute as `xlink:NAME`).
    Element { ns: Ns, tag: String, attrs: Vec<(String, String)> },
    Text(String),
    Comment(String),
}

#[derive(Clone, Debug)]
pub struct Node {
    pub kind: Kind,
    pub parent: Option<usize>,
    pub children: Vec<usize>,
}

/// A template: its HTML and refs, and a fragment for each namespace it was cloned into (made at
/// the first CLONE there, as `runtime.js` `fragOf` and the Blitz applier's prototypes).
struct Tmpl {
    html: String,
    refs: Vec<Vec<u32>>,
    frags: HashMap<Ns, usize>,
}

/// A handler a node listens with: (event, block handle, handler index).
pub type Listener = (String, u32, u32, u8);

pub struct Dom {
    pub nodes: Vec<Node>,
    /// The root (the main window's `<body>`, handle 0's parent of everything).
    pub root: usize,
    handles: Vec<usize>,
    templates: HashMap<u32, Tmpl>,
    listeners: HashMap<usize, Vec<Listener>>,
    /// Live subscriptions: (block, index) -> (kind, arg).
    pub subs: HashMap<(u32, u32), (String, String)>,
    /// The top nodes of the ranges of leaving blocks (not the view's any more) -> the base
    /// handles of the leaves that mark them.
    leaving: HashMap<usize, Vec<u32>>,
}

impl Default for Dom {
    fn default() -> Self {
        Self::new()
    }
}

fn esc(t: &str) -> String {
    t.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;")
}

/// An attribute the render law compares: all but the `open` of a `details`, which the user
/// toggles as in a browser (BOINK_SPECS 6.5; spec host mutant `details-open-compared`).
pub fn law_attr(tag: &str, name: &str) -> bool {
    name != "open" || tag != "details" || crate::store::mutant("details-open-compared")
}

fn esc_attr(t: &str) -> String {
    esc(t).replace('"', "&quot;")
}

impl Dom {
    pub fn new() -> Dom {
        let mut d = Dom { nodes: Vec::new(), root: 0, handles: Vec::new(), templates: HashMap::new(), listeners: HashMap::new(), subs: HashMap::new(), leaving: HashMap::new() };
        d.root = d.add(Kind::Element { ns: Ns::Html, tag: "body".into(), attrs: Vec::new() });
        d
    }

    fn add(&mut self, kind: Kind) -> usize {
        self.nodes.push(Node { kind, parent: None, children: Vec::new() });
        self.nodes.len() - 1
    }

    fn append(&mut self, parent: usize, child: usize) {
        self.detach(child);
        self.nodes[child].parent = Some(parent);
        self.nodes[parent].children.push(child);
    }

    fn detach(&mut self, n: usize) {
        if let Some(p) = self.nodes[n].parent.take() {
            self.nodes[p].children.retain(|&c| c != n);
        }
    }

    fn insert_before(&mut self, n: usize, before: usize) {
        self.detach(n);
        let p = self.nodes[before].parent.expect("insert before a node with no parent");
        let at = self.nodes[p].children.iter().position(|&c| c == before).unwrap();
        self.nodes[p].children.insert(at, n);
        self.nodes[n].parent = Some(p);
    }

    /// A fragment of template or static-render HTML whose top elements are in `ns`
    /// (`runtime.js` `build`, through `fragment::build`).
    pub fn build(&mut self, html: &str, ns: Ns) -> usize {
        let frag = self.add(Kind::Fragment);
        for k in fragment::build(self, html, ns) {
            self.append(frag, k);
        }
        frag
    }

    /// The namespace a child element of `n` gets.
    fn child_ns(&self, n: usize) -> Ns {
        match &self.nodes[n].kind {
            Kind::Element { ns, tag, .. } => ns.child_of(tag),
            _ => Ns::Html,
        }
    }

    fn deep_clone(&mut self, n: usize) -> usize {
        let c = self.add(self.nodes[n].kind.clone());
        for k in self.nodes[n].children.clone() {
            let kc = self.deep_clone(k);
            self.append(c, kc);
        }
        c
    }

    fn node(&self, h: u32) -> usize {
        match self.handles.get(h as usize) {
            Some(&n) if n != usize::MAX => n,
            _ => panic!("opdom: no node for handle {h}"),
        }
    }

    /// The node of a handle, if it has one.
    pub fn node_of(&self, h: u32) -> Option<usize> {
        match self.handles.get(h as usize) {
            Some(&n) if n != usize::MAX => Some(n),
            _ => None,
        }
    }

    /// The document-order position of every node under the root.
    pub fn order(&self) -> HashMap<usize, usize> {
        let mut all = Vec::new();
        self.walk(self.root, &mut all);
        all.into_iter().enumerate().map(|(k, n)| (n, k)).collect()
    }

    fn set_handle(&mut self, h: u32, n: usize) {
        let h = h as usize;
        if self.handles.len() <= h {
            self.handles.resize(h + 1, usize::MAX);
        }
        self.handles[h] = n;
    }

    fn insert(&mut self, n: usize, before: u32) {
        if before == NONE {
            self.append(self.root, n);
        } else {
            let b = self.node(before);
            self.insert_before(n, b);
        }
    }

    /// The siblings from handle `first` to handle `last`, in order.
    fn range(&self, first: u32, last: u32) -> Vec<usize> {
        let (f, l) = (self.node(first), self.node(last));
        let p = self.nodes[f].parent.expect("a range with no parent");
        let kids = &self.nodes[p].children;
        let a = kids.iter().position(|&c| c == f).unwrap();
        let b = kids.iter().position(|&c| c == l).expect("range ends under another parent");
        kids[a..=b].to_vec()
    }

    /// Set (or, with None, remove) attribute `name` of element `n`, by the name the tree rules
    /// give it on that element; a set keeps the attribute's place (DOM `setAttribute`).
    fn set_attr(&mut self, n: usize, name: &str, value: Option<&str>) {
        if let Kind::Element { ns, attrs, .. } = &mut self.nodes[n].kind {
            let name = fragment::attr_name(*ns, name);
            let name = name.qualified();
            match (attrs.iter().position(|(k, _)| *k == name), value) {
                (Some(i), Some(v)) => attrs[i].1 = v.to_string(),
                (None, Some(v)) => attrs.push((name.into_owned(), v.to_string())),
                (Some(i), None) => {
                    attrs.remove(i);
                }
                (None, None) => {}
            }
        } else {
            panic!("opdom: attribute {name} on a node that is not an element");
        }
    }

    /// Apply one op (`runtime.js` `runOps`).
    pub fn apply(&mut self, op: &Op) {
        match op {
            Op::Template { id, html, refs } => {
                // The fragments are made at the first CLONE into each namespace; an id sent
                // again (E8) drops the old ones.
                self.templates.insert(*id, Tmpl { html: html.clone(), refs: refs.clone(), frags: HashMap::new() });
            }
            Op::Clone { tmpl, base, before } => {
                let parent = if *before == NONE { Some(self.root) } else { self.nodes[self.node(*before)].parent };
                let ns = parent.map_or(Ns::Html, |p| self.child_ns(p));
                let Some(mut t) = self.templates.remove(tmpl) else { crate::roc::fatal(&format!("opdom: no template {tmpl}")) };
                let src = match t.frags.get(&ns) {
                    Some(&f) => f,
                    None => {
                        let f = self.build(&t.html, ns);
                        t.frags.insert(ns, f);
                        f
                    }
                };
                let frag = self.deep_clone(src);
                for (r, path) in t.refs.iter().enumerate() {
                    // The spec gate's host mutant: a ref that names no node must be the fatal error below.
                    let path: &[u32] = if crate::store::mutant("opdom-ref-path") { &[] } else { path };
                    let tops = &self.nodes[frag].children;
                    let Some(n) = fragment::resolve(tops, path, |n| self.nodes.get(n).map(|x| &x.children[..])) else {
                        crate::roc::fatal(&fragment::ref_miss("opdom", *tmpl, r, path, &t.html, tops.len()));
                    };
                    self.set_handle(base + r as u32, n);
                }
                self.templates.insert(*tmpl, t);
                for k in self.nodes[frag].children.clone() {
                    self.insert(k, *before);
                }
            }
            Op::Text { h, value } => {
                let n = self.node(*h);
                match &mut self.nodes[n].kind {
                    Kind::Text(s) => *s = value.clone(),
                    // A text hole starts as a comment in the template.
                    Kind::Comment(_) => {
                        let t = self.add(Kind::Text(value.clone()));
                        self.insert_before(t, n);
                        self.detach(n);
                        self.set_handle(*h, t);
                    }
                    _ => panic!("opdom: TEXT on an element"),
                }
            }
            Op::Attr { h, name, value } | Op::Prop { h, name, value } => {
                let n = self.node(*h);
                self.set_attr(n, name, Some(value));
            }
            Op::Bool { h, name, on } => {
                let n = self.node(*h);
                self.set_attr(n, name, if *on { Some("") } else { None });
            }
            Op::On { h, event, block, handler, flags } => {
                let n = self.node(*h);
                let l = self.listeners.entry(n).or_default();
                l.retain(|(e, ..)| e != event);
                l.push((event.clone(), *block, *handler, *flags));
            }
            Op::Move { first, last, before } => {
                for n in self.range(*first, *last) {
                    self.insert(n, *before);
                }
            }
            Op::Remove { first, last } => {
                for n in self.range(*first, *last) {
                    self.detach(n);
                    self.leaving.remove(&n);
                }
            }
            Op::Intro { .. } | Op::Flip { .. } | Op::Hole { .. } | Op::Lazy(_) => {}
            Op::Leave { first, last, base, .. } => {
                for n in self.range(*first, *last) {
                    self.leaving.entry(n).or_default().push(*base);
                }
            }
            Op::Revive { first, last, base } => {
                for n in self.range(*first, *last) {
                    if let Some(marks) = self.leaving.get_mut(&n) {
                        marks.retain(|b| b != base);
                        if marks.is_empty() {
                            self.leaving.remove(&n);
                        }
                    }
                }
            }
            Op::Sub { block, index, kind, arg } => {
                self.subs.insert((*block, *index), (kind.clone(), arg.clone()));
                crate::nav::sub_changed(kind, arg, true);
            }
            Op::Unsub { block, index } => {
                if let Some((kind, arg)) = self.subs.remove(&(*block, *index)) {
                    crate::nav::sub_changed(&kind, &arg, false);
                }
            }
        }
    }

    /// The canonical form (`runtime.js` `canon`): comments dropped, adjacent texts
    /// joined, attributes sorted; without the nodes of leaving blocks and the `open` of a
    /// `details` (`law_attr`).
    pub fn canon(&self, n: usize) -> String {
        let mut out = String::new();
        let mut text = String::new();
        for &c in &self.nodes[n].children {
            if self.leaving.contains_key(&c) {
                continue;
            }
            match &self.nodes[c].kind {
                Kind::Text(s) => text.push_str(s),
                Kind::Element { tag, attrs, .. } => {
                    out.push_str(&esc(&text));
                    text.clear();
                    let mut a: Vec<String> = attrs.iter().filter(|(k, _)| law_attr(tag, k)).map(|(k, v)| format!("{k}=\"{}\"", esc_attr(v))).collect();
                    a.sort();
                    let mut open = vec![tag.clone()];
                    open.extend(a);
                    out.push_str(&format!("<{}>{}</{tag}>", open.join(" "), self.canon(c)));
                }
                _ => {}
            }
        }
        out.push_str(&esc(&text));
        out
    }

    /// The canonical form of a static render (`View.render_in`), for the render law: built in the
    /// HTML namespace (the root is a `<body>`).
    pub fn canon_html(&mut self, html: &str) -> String {
        let f = self.build(html, Ns::Html);
        let s = self.canon(f);
        // Free the detached nodes of this check.
        self.nodes.truncate(f);
        s
    }

    fn walk(&self, n: usize, out: &mut Vec<usize>) {
        out.push(n);
        for &c in &self.nodes[n].children {
            self.walk(c, out);
        }
    }

    /// Elements under the root in document order that match a selector: compounds
    /// of `tag`, `#id`, `.class` and `[name=value]`, separated by spaces (descendant).
    pub fn query_all(&self, sel: &str) -> Vec<usize> {
        let parts: Vec<Compound> = sel.split_whitespace().map(Compound::parse).collect();
        let mut all = Vec::new();
        self.walk(self.root, &mut all);
        all.into_iter().filter(|&n| n != self.root && self.matches(n, &parts)).collect()
    }

    fn matches(&self, n: usize, parts: &[Compound]) -> bool {
        let Some((last, rest)) = parts.split_last() else { return true };
        if !self.matches_one(n, last) {
            return false;
        }
        let mut at = self.nodes[n].parent;
        let mut rest = rest;
        while let Some((want, before)) = rest.split_last() {
            loop {
                match at {
                    None => return false,
                    Some(a) if a == self.root => return false,
                    Some(a) => {
                        at = self.nodes[a].parent;
                        if self.matches_one(a, want) {
                            break;
                        }
                    }
                }
            }
            rest = before;
        }
        true
    }

    fn matches_one(&self, n: usize, c: &Compound) -> bool {
        let Kind::Element { tag, attrs, .. } = &self.nodes[n].kind else { return false };
        let get = |k: &str| attrs.iter().find(|(a, _)| a == k).map(|(_, v)| v.as_str());
        (c.tag.is_empty() || *tag == c.tag)
            && c.id.as_deref().is_none_or(|id| get("id") == Some(id))
            && c.classes.iter().all(|cl| get("class").is_some_and(|v| v.split_whitespace().any(|x| x == cl)))
            && c.attrs.iter().all(|(k, v)| get(k) == Some(v.as_str()))
    }

    pub fn query(&self, sel: &str) -> Option<usize> {
        self.query_all(sel).into_iter().next()
    }

    pub fn text_content(&self, n: usize) -> String {
        match &self.nodes[n].kind {
            Kind::Text(s) => s.clone(),
            Kind::Comment(_) => String::new(),
            _ => self.nodes[n].children.iter().map(|&c| self.text_content(c)).collect(),
        }
    }

    pub fn attr(&self, n: usize, name: &str) -> Option<String> {
        match &self.nodes[n].kind {
            Kind::Element { attrs, .. } => attrs.iter().find(|(k, _)| k == name).map(|(_, v)| v.clone()),
            _ => None,
        }
    }

    /// The handlers an event at node `target` runs, nearest first (`runtime.js`
    /// `onEvent`); an event that does not bubble runs only its target's, and a `|stop`
    /// handler is the last (JF4).
    pub fn handlers_for(&self, target: usize, event: &str, bubbles: bool) -> Vec<(u32, u32)> {
        let mut found = Vec::new();
        let mut at = Some(target);
        let mut stop = false;
        while let Some(n) = at {
            if let Some(ls) = self.listeners.get(&n) {
                for (e, b, h, f) in ls {
                    if e == event {
                        found.push((*b, *h));
                        stop |= f & crate::router::STOP != 0;
                    }
                }
            }
            if n == self.root || !bubbles || stop {
                break;
            }
            at = self.nodes[n].parent;
        }
        found
    }
}

/// The text DOM is a sink of the host's reader (`fragment::build`).
impl Sink for Dom {
    type Node = usize;
    fn element(&mut self, ns: Ns, name: &str, attrs: Vec<(AttrName<'_>, String)>) -> usize {
        let attrs = attrs.into_iter().map(|(a, v)| (a.qualified().into_owned(), v)).collect();
        self.add(Kind::Element { ns, tag: name.to_string(), attrs })
    }
    fn text(&mut self, text: &str) -> usize {
        self.add(Kind::Text(text.to_string()))
    }
    fn comment(&mut self, text: &str) -> usize {
        self.add(Kind::Comment(text.to_string()))
    }
    fn append(&mut self, parent: usize, child: usize) {
        Dom::append(self, parent, child);
    }
}

/// One compound selector.
struct Compound {
    tag: String,
    id: Option<String>,
    classes: Vec<String>,
    attrs: Vec<(String, String)>,
}

impl Compound {
    fn parse(s: &str) -> Compound {
        let mut c = Compound { tag: String::new(), id: None, classes: Vec::new(), attrs: Vec::new() };
        let mut rest = s;
        let end = rest.find(['#', '.', '[']).unwrap_or(rest.len());
        c.tag = rest[..end].to_string();
        rest = &rest[end..];
        while !rest.is_empty() {
            let kind = rest.as_bytes()[0];
            if kind == b'[' {
                let close = rest.find(']').unwrap_or(rest.len());
                let inner = &rest[1..close];
                let (k, v) = inner.split_once('=').unwrap_or((inner, ""));
                c.attrs.push((k.to_string(), v.trim_matches('"').to_string()));
                rest = &rest[(close + 1).min(rest.len())..];
            } else {
                let end = rest[1..].find(['#', '.', '[']).map_or(rest.len(), |i| i + 1);
                let name = rest[1..end].to_string();
                if kind == b'#' { c.id = Some(name) } else { c.classes.push(name) }
                rest = &rest[end..];
            }
        }
        c
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn build_and_canon() {
        let mut d = Dom::new();
        let f = d.build("<div class=\"a\" id=\"x\">a &amp; b<!----><input type=\"text\"><br></div>", Ns::Html);
        assert_eq!(d.canon(f), "<div class=\"a\" id=\"x\">a &amp; b<input type=\"text\"></input><br></br></div>");
    }

    #[test]
    fn raw_text_of_style_and_script() {
        let mut d = Dom::new();
        let f = d.build("<style>a > b { content: \"<&amp;>\" }</style><script>if (a < b) {}</script><p>a &lt; b</p>", Ns::Html);
        // As it is in the raw text elements (the canon escapes every text the same way).
        assert_eq!(d.canon(f), "<style>a &gt; b { content: \"&lt;&amp;amp;&gt;\" }</style><script>if (a &lt; b) {}</script><p>a &lt; b</p>");
    }

    #[test]
    fn clone_text_and_events() {
        let mut d = Dom::new();
        d.apply(&Op::Template { id: 0, html: "<p><!----></p><button>+</button>".into(), refs: vec![vec![0], vec![0, 0], vec![1]] });
        d.apply(&Op::Clone { tmpl: 0, base: 0, before: NONE });
        d.apply(&Op::Text { h: 1, value: "5".into() });
        d.apply(&Op::On { h: 2, event: "click".into(), block: 0, handler: 3, flags: 0 });
        assert_eq!(d.canon(d.root), "<p>5</p><button>+</button>");
        let b = d.query("button").unwrap();
        assert_eq!(d.handlers_for(b, "click", true), vec![(0, 3)]);
        d.apply(&Op::Remove { first: 0, last: 0 });
        assert_eq!(d.canon(d.root), "<button>+</button>");
    }

    use crate::fragment::testing::{self, View};

    fn view(d: &Dom) -> impl Fn(usize) -> View<usize> + '_ {
        |n| match &d.nodes[n].kind {
            Kind::Element { ns, tag, attrs } => View::Element { ns: *ns, name: tag.clone(), attrs: attrs.clone(), kids: d.nodes[n].children.clone() },
            Kind::Text(t) => View::Text(t.clone()),
            Kind::Comment(t) => View::Comment(t.clone()),
            Kind::Fragment => View::Comment("fragment".into()),
        }
    }

    fn built(html: &str, ns: Ns) -> String {
        let mut d = Dom::new();
        let f = d.build(html, ns);
        testing::dump(&d.nodes[f].children, &view(&d))
    }

    /// XS1d: opdom is a sink of the host's reader, so it builds the printed cases as the
    /// reader's own tests have them, and every ref of a case names its node.
    #[test]
    fn printed_cases() {
        for c in testing::CASES {
            let mut d = Dom::new();
            let f = d.build(c.html, c.ns);
            let tops = d.nodes[f].children.clone();
            assert_eq!(testing::dump(&tops, &view(&d)), c.tree, "case {}", c.name);
            for (path, want) in c.refs {
                let n = fragment::resolve(&tops, path, |n| d.nodes.get(n).map(|x| &x.children[..])).unwrap_or_else(|| panic!("case {}: ref {path:?}", c.name));
                assert_eq!(testing::named(&view(&d), n), *want, "case {}: ref {path:?}", c.name);
            }
        }
        for (ns, html, want) in testing::XS1D_VECTORS {
            assert_eq!(built(html, *ns), *want, "{html:?}");
        }
    }

    /// The XS1 (f) payloads (their trees pinned) and the probe's 18,720 inputs, 430 of which
    /// panicked in opdom's old reader (`expect` at :138 and :169, `b[i + 1]` at :142).
    #[test]
    fn names_from_the_model() {
        for (html, want) in testing::PAYLOADS {
            assert_eq!(built(html, Ns::Html), *want, "{html:?}");
            let mut d = Dom::new();
            d.canon_html(html);
        }
        let mut d = Dom::new();
        let mut n = 0;
        for html in testing::names_search() {
            d.canon_html(&html);
            n += 1;
        }
        assert_eq!(n, 18_720);
    }

    #[test]
    fn total() {
        let mut d = Dom::new();
        for html in testing::totality_inputs(20_000) {
            let f = d.build(&html, Ns::Html);
            d.nodes.truncate(f);
        }
    }

    /// A template is built in the namespace of the parent it is cloned into (one fragment per
    /// namespace), and ATTR names follow the element's namespace: folded on HTML elements,
    /// kept on SVG ones, `xlink:` in the xlink namespace.
    #[test]
    fn namespaces_and_attribute_names() {
        let mut d = Dom::new();
        d.apply(&Op::Template { id: 0, html: "<svg><!----></svg><DIV><!----></DIV>".into(), refs: vec![vec![0, 0], vec![1, 0], vec![1]] });
        d.apply(&Op::Template { id: 1, html: "<Use viewBox=\"0 0 1 1\"></Use>".into(), refs: vec![vec![0]] });
        d.apply(&Op::Clone { tmpl: 0, base: 0, before: NONE });
        d.apply(&Op::Clone { tmpl: 1, base: 3, before: 0 });
        d.apply(&Op::Clone { tmpl: 1, base: 4, before: 1 });
        d.apply(&Op::Attr { h: 3, name: "xlink:href".into(), value: "#a".into() });
        d.apply(&Op::Attr { h: 4, name: "tabIndex".into(), value: "1".into() });
        d.apply(&Op::Attr { h: 2, name: "tabIndex".into(), value: "2".into() });
        d.apply(&Op::Attr { h: 2, name: "TABINDEX".into(), value: "3".into() });
        assert_eq!(d.templates[&1].frags.len(), 2, "one fragment per namespace");
        assert_eq!(testing::dump(&d.nodes[d.root].children.clone(), &view(&d)), r##"<svg:svg><svg:Use viewBox="0 0 1 1" xlink:href="#a"></><!----></><div tabindex="3"><use viewbox="0 0 1 1" tabindex="1"></><!----></>"##);
        assert_eq!(d.canon(d.root), r##"<svg><Use viewBox="0 0 1 1" xlink:href="#a"></Use></svg><div tabindex="3"><use tabindex="1" viewbox="0 0 1 1"></use></div>"##);
    }
}
