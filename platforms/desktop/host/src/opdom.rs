//! A small text DOM that applies the engine's op buffer, for headless tests of the
//! engine and the render law with no renderer (milestone M0; the Blitz applier of M2
//! applies the same ops to `blitz-dom`). It is a port of `runtime.js`'s `apply` and
//! `build` (platforms/web/www/runtime.js): templates are built from their HTML
//! with no parser rules (tags, quoted attributes, the four escapes, comments as
//! anchors), cloned per block, and nodes are addressed by handle; handle refs are
//! template paths. `canon` is runtime.js's canonical form for the render law.
//!
//! LEAVE (docs/ANIMATION_DESIGN.md 4.2): the nodes of a leaving block stay until the
//! engine removes them; `canon` skips them, as `runtime.js` does. This DOM plays no
//! phases. It gets every op, also when a Blitz document plays them, so it gets the
//! REVIVE ops (4.4) too: a REVIVE takes away the mark of its own leave only, as a top
//! node can be in the ranges of two leaves (an item that leaves in a part that leaves).

use crate::engine::{NONE, Op};
use std::collections::HashMap;

const VOID: [&str; 12] = ["area", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr"];

#[derive(Clone, Debug)]
pub enum Kind {
    Fragment,
    Element { tag: String, attrs: Vec<(String, String)> },
    Text(String),
    Comment(String),
}

#[derive(Clone, Debug)]
pub struct Node {
    pub kind: Kind,
    pub parent: Option<usize>,
    pub children: Vec<usize>,
}

struct Tmpl {
    refs: Vec<Vec<u32>>,
    frag: usize,
}

/// A handler a node listens with: (event, block handle, handler index).
pub type Listener = (String, u32, u32);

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

fn unescape(t: &str) -> String {
    if !t.contains('&') {
        return t.to_string();
    }
    t.replace("&lt;", "<").replace("&gt;", ">").replace("&quot;", "\"").replace("&amp;", "&")
}

fn esc(t: &str) -> String {
    t.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;")
}

fn esc_attr(t: &str) -> String {
    esc(t).replace('"', "&quot;")
}

impl Dom {
    pub fn new() -> Dom {
        let mut d = Dom { nodes: Vec::new(), root: 0, handles: Vec::new(), templates: HashMap::new(), listeners: HashMap::new(), subs: HashMap::new(), leaving: HashMap::new() };
        d.root = d.add(Kind::Element { tag: "body".into(), attrs: Vec::new() });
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

    /// A fragment from template or static-render HTML (`runtime.js` `build`).
    pub fn build(&mut self, html: &str) -> usize {
        let frag = self.add(Kind::Fragment);
        let mut stack = vec![frag];
        let b = html.as_bytes();
        let mut i = 0;
        while i < b.len() {
            let top = *stack.last().unwrap();
            let raw = match &self.nodes[top].kind {
                Kind::Element { tag, .. } if tag == "style" || tag == "script" => Some(tag.clone()),
                _ => None,
            };
            if let Some(tag) = raw {
                // Raw text (`style`, `script`): as it is up to the end tag, no escapes.
                let close = format!("</{tag}");
                let end = html[i..].find(&close).map_or(b.len(), |j| i + j);
                if end > i {
                    let t = self.add(Kind::Text(html[i..end].to_string()));
                    self.append(top, t);
                }
                stack.pop();
                i = if end < b.len() { end + html[end..].find('>').expect("unterminated tag") + 1 } else { end };
            } else if b[i] != b'<' {
                let end = html[i..].find('<').map_or(b.len(), |j| i + j);
                let t = self.add(Kind::Text(unescape(&html[i..end])));
                self.append(top, t);
                i = end;
            } else if html[i..].starts_with("<!--") {
                let end = i + 4 + html[i + 4..].find("-->").expect("unterminated comment");
                let c = self.add(Kind::Comment(html[i + 4..end].to_string()));
                self.append(top, c);
                i = end + 3;
            } else if b[i + 1] == b'/' {
                stack.pop();
                i += html[i..].find('>').expect("unterminated tag") + 1;
            } else {
                i += 1;
                let start = i;
                while i < b.len() && !b[i].is_ascii_whitespace() && b[i] != b'>' {
                    i += 1;
                }
                let tag = html[start..i].to_string();
                let mut attrs = Vec::new();
                loop {
                    let ws = i;
                    while i < b.len() && b[i].is_ascii_whitespace() {
                        i += 1;
                    }
                    if i == ws || i >= b.len() || b[i] == b'>' {
                        break;
                    }
                    let ns = i;
                    while i < b.len() && !b[i].is_ascii_whitespace() && b[i] != b'=' && b[i] != b'>' {
                        i += 1;
                    }
                    let name = html[ns..i].to_string();
                    let mut value = String::new();
                    if html[i..].starts_with("=\"") {
                        let vs = i + 2;
                        let ve = vs + html[vs..].find('"').expect("unterminated attribute");
                        value = unescape(&html[vs..ve]);
                        i = ve + 1;
                    }
                    attrs.push((name, value));
                }
                i += html[i..].find('>').expect("unterminated tag") + 1;
                let void = VOID.contains(&tag.as_str());
                let el = self.add(Kind::Element { tag, attrs });
                self.append(top, el);
                if !void {
                    stack.push(el);
                }
            }
        }
        frag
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

    fn set_attr(&mut self, n: usize, name: &str, value: Option<&str>) {
        if let Kind::Element { attrs, .. } = &mut self.nodes[n].kind {
            attrs.retain(|(k, _)| k != name);
            if let Some(v) = value {
                attrs.push((name.to_string(), v.to_string()));
            }
        } else {
            panic!("opdom: attribute {name} on a node that is not an element");
        }
    }

    /// Apply one op (`runtime.js` `runOps`).
    pub fn apply(&mut self, op: &Op) {
        match op {
            Op::Template { id, html, refs } => {
                let frag = self.build(html);
                self.templates.insert(*id, Tmpl { refs: refs.clone(), frag });
            }
            Op::Clone { tmpl, base, before } => {
                let t = self.templates.get(tmpl).unwrap_or_else(|| panic!("opdom: no template {tmpl}"));
                let (src, refs) = (t.frag, t.refs.clone());
                let frag = self.deep_clone(src);
                for (r, path) in refs.iter().enumerate() {
                    let mut n = frag;
                    for &ix in path {
                        n = self.nodes[n].children[ix as usize];
                    }
                    self.set_handle(base + r as u32, n);
                }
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
            Op::On { h, event, block, handler } => {
                let n = self.node(*h);
                let l = self.listeners.entry(n).or_default();
                l.retain(|(e, _, _)| e != event);
                l.push((event.clone(), *block, *handler));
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
            Op::Intro { .. } | Op::Flip { .. } => {}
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
            }
            Op::Unsub { block, index } => {
                self.subs.remove(&(*block, *index));
            }
        }
    }

    /// The canonical form (`runtime.js` `canon`): comments dropped, adjacent texts
    /// joined, attributes sorted; without the nodes of leaving blocks.
    pub fn canon(&self, n: usize) -> String {
        let mut out = String::new();
        let mut text = String::new();
        for &c in &self.nodes[n].children {
            if self.leaving.contains_key(&c) {
                continue;
            }
            match &self.nodes[c].kind {
                Kind::Text(s) => text.push_str(s),
                Kind::Element { tag, attrs } => {
                    out.push_str(&esc(&text));
                    text.clear();
                    let mut a: Vec<String> = attrs.iter().map(|(k, v)| format!("{k}=\"{}\"", esc_attr(v))).collect();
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

    /// The canonical form of a static render (`View.render`), for the render law.
    pub fn canon_html(&mut self, html: &str) -> String {
        let f = self.build(html);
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
        let Kind::Element { tag, attrs } = &self.nodes[n].kind else { return false };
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
    /// `onEvent`); an event that does not bubble runs only its target's.
    pub fn handlers_for(&self, target: usize, event: &str, bubbles: bool) -> Vec<(u32, u32)> {
        let mut found = Vec::new();
        let mut at = Some(target);
        while let Some(n) = at {
            if let Some(ls) = self.listeners.get(&n) {
                for (e, b, h) in ls {
                    if e == event {
                        found.push((*b, *h));
                    }
                }
            }
            if n == self.root || !bubbles {
                break;
            }
            at = self.nodes[n].parent;
        }
        found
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
        let f = d.build("<div class=\"a\" id=\"x\">a &amp; b<!----><input type=\"text\"><br></div>");
        assert_eq!(d.canon(f), "<div class=\"a\" id=\"x\">a &amp; b<input type=\"text\"></input><br></br></div>");
    }

    #[test]
    fn raw_text_of_style_and_script() {
        let mut d = Dom::new();
        let f = d.build("<style>a > b { content: \"<&amp;>\" }</style><script>if (a < b) {}</script><p>a &lt; b</p>");
        // As it is in the raw text elements (the canon escapes every text the same way).
        assert_eq!(d.canon(f), "<style>a &gt; b { content: \"&lt;&amp;amp;&gt;\" }</style><script>if (a &lt; b) {}</script><p>a &lt; b</p>");
    }

    #[test]
    fn clone_text_and_events() {
        let mut d = Dom::new();
        d.apply(&Op::Template { id: 0, html: "<p><!----></p><button>+</button>".into(), refs: vec![vec![0], vec![0, 0], vec![1]] });
        d.apply(&Op::Clone { tmpl: 0, base: 0, before: NONE });
        d.apply(&Op::Text { h: 1, value: "5".into() });
        d.apply(&Op::On { h: 2, event: "click".into(), block: 0, handler: 3 });
        assert_eq!(d.canon(d.root), "<p>5</p><button>+</button>");
        let b = d.query("button").unwrap();
        assert_eq!(d.handlers_for(b, "click", true), vec![(0, 3)]);
        d.apply(&Op::Remove { first: 0, last: 0 });
        assert_eq!(d.canon(d.root), "<button>+</button>");
    }
}
