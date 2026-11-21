//! The op applier on a `blitz-dom` document (docs/gpu/blitz-design.md 2.4): the engine's
//! op buffer applied to Blitz, a port of `runtime.js`'s `apply` with the same handle
//! table semantics as the text DOM (`opdom`, which stays beside it as the engine's
//! renderer-free test bed; `view::flush` feeds both).
//!
//! - TEMPLATE: the HTML is parsed once per document by blitz-html's html5ever sink into
//!   a detached `<template>` element; its top-level children are the prototype.
//! - CLONE: `deep_clone_node` of each top-level child, refs resolved as paths from the
//!   fragment (the first step picks the top-level child), inserted before the `before`
//!   handle or at the end of `<body>` (the root has no handle).
//! - TEXT on a comment (a text hole starts as `<!---->`) replaces it with a text node.
//! - PROP `value` on a text input keeps the editor (its caret and an IME composition in
//!   progress) when the value is already the editor's committed text, as `runtime.js` only
//!   sets the property when it differs.
//! - BOOL `checked` also sets the checkbox state (Blitz parses only "true"/"false").
//! - REMOVE drops the nodes (the engine never reinserts a removed block: its handles go
//!   back to the template's free list) and forgets their listeners.
//! - `<style>`: the engine writes template text escaped (`&lt;`), but `<style>` is raw text
//!   for html5ever, so the applier unescapes the four escapes there (the meaning the view's
//!   author wrote; see the M2 notes in blitz-design.md 12 for the web side).
//!
//! The render law compares `canon()` of `<body>` with the static render.

use crate::engine::{NONE, Op};
use crate::shell::{AssetNet, BASE_URL, HostShell};
use blitz_dom::{BaseDocument, DocumentConfig, LocalName, Node, NodeData, NodeId, QualName, UserAgentStylesheet, local_name, ns};
use blitz_html::{DocumentHtmlParser, HtmlDocument};
use blitz_traits::shell::{ColorScheme, Viewport};
use std::collections::HashMap;
use std::sync::Arc;

const VOID: [&str; 14] = ["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr"];

/// The host's additions to Blitz's user-agent sheet.
const HOST_UA_CSS: &str = "shp-window { display: block; }\n";

/// A handler a node listens with: (event, block handle, handler index).
pub type Listener = (String, u32, u32);

pub struct BlitzView {
    pub doc: HtmlDocument,
    pub shell: Arc<HostShell>,
    pub body: NodeId,
    handles: Vec<Option<NodeId>>,
    /// Template id -> (the top-level nodes of its parsed fragment, detached; its refs).
    templates: HashMap<u32, (Vec<NodeId>, Vec<Vec<u32>>)>,
    pub listeners: HashMap<NodeId, Vec<Listener>>,
    /// The focused text field and its value when it got the focus (`change` on commit).
    pub focus_value: Option<(NodeId, String)>,
    /// The main window's element (`shp-window`), once mounted.
    pub window_el: Option<NodeId>,
    /// The window size the app asked for (`shp-window` `width`/`height`, logical px).
    pub window_size: Option<(f64, f64)>,
    /// Ops were applied since the last `take_dirty`.
    dirty: bool,
}

fn attr_name(name: &str) -> QualName {
    QualName::new(None, ns!(), LocalName::from(name))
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

/// The document config every host document gets (embedded assets, our shell).
pub fn config(shell: &Arc<HostShell>, w: u32, h: u32, scale: f32) -> DocumentConfig {
    DocumentConfig {
        viewport: Some(Viewport::new((w as f32 * scale) as u32, (h as f32 * scale) as u32, scale, ColorScheme::Light)),
        base_url: Some(BASE_URL.into()),
        ua_stylesheets: vec![UserAgentStylesheet::default_sheet(), UserAgentStylesheet::parse(HOST_UA_CSS)],
        net_provider: Some(Arc::new(AssetNet)),
        shell_provider: Some(shell.clone()),
        html_parser_provider: Some(Arc::new(blitz_html::HtmlProvider)),
        ..Default::default()
    }
}

impl BlitzView {
    /// An empty document (`<html><head></head><body></body></html>`) with a viewport of
    /// `w` x `h` logical px at `scale`.
    pub fn new(shell: Arc<HostShell>, w: u32, h: u32, scale: f32) -> BlitzView {
        let doc = HtmlDocument::from_html("<!DOCTYPE html><html><head></head><body></body></html>", config(&shell, w, h, scale));
        let body = doc.query_selector("body").ok().flatten().expect("the document has a body");
        BlitzView {
            doc,
            shell,
            body,
            handles: Vec::new(),
            templates: HashMap::new(),
            listeners: HashMap::new(),
            focus_value: None,
            window_el: None,
            window_size: None,
            dirty: true,
        }
    }

    pub fn base(&self) -> &BaseDocument {
        &self.doc
    }

    /// Ops were applied since the last call.
    pub fn take_dirty(&mut self) -> bool {
        std::mem::replace(&mut self.dirty, false)
    }

    pub fn mark_dirty(&mut self) {
        self.dirty = true;
    }

    /// The node of a handle.
    pub fn node_of(&self, h: u32) -> Option<NodeId> {
        self.handles.get(h as usize).copied().flatten()
    }

    /// Apply a batch of ops in one `mutate()` (the mutator's drop processes `<style>`
    /// elements and form owners once), then load what they linked (stylesheets).
    pub fn apply_all(&mut self, ops: &[Op]) {
        if ops.is_empty() {
            return;
        }
        self.dirty = true;
        let mut window_attr = false;
        {
            let BlitzView { doc, body, handles, templates, listeners, focus_value, window_el, .. } = self;
            let mut m = doc.mutate();
            let body = *body;
            let node = |handles: &Vec<Option<NodeId>>, h: u32| -> NodeId {
                handles.get(h as usize).copied().flatten().unwrap_or_else(|| crate::roc::fatal(&format!("blitz applier: no node for handle {h}")))
            };
            let set_handle = |handles: &mut Vec<Option<NodeId>>, h: u32, n: NodeId| {
                let h = h as usize;
                if handles.len() <= h {
                    handles.resize(h + 1, None);
                }
                handles[h] = Some(n);
            };
            for op in ops {
                match op {
                    Op::Template { id, html, refs } => {
                        let t = m.create_element(QualName::new(None, ns!(html), local_name!("template")), Vec::new());
                        DocumentHtmlParser::parse_inner_html_into_mutator(&mut m, t, html);
                        let mut kids: Vec<NodeId> = m.child_ids(t).to_vec();
                        if kids.is_empty() {
                            if let Some(c) = m.try_template_contents(t) {
                                kids = m.child_ids(c).to_vec();
                            }
                        }
                        unescape_raw_text(&mut m, &kids);
                        templates.insert(*id, (kids, refs.clone()));
                    }
                    Op::Clone { tmpl, base, before } => {
                        let (kids, refs) = templates.get(tmpl).cloned().unwrap_or_else(|| crate::roc::fatal(&format!("blitz applier: no template {tmpl}")));
                        let clones: Vec<NodeId> = kids.iter().map(|&k| m.deep_clone_node(k)).collect();
                        for (r, path) in refs.iter().enumerate() {
                            let mut n = clones[path[0] as usize];
                            for &ix in &path[1..] {
                                n = m.doc.get_node(n).unwrap().children[ix as usize];
                            }
                            set_handle(handles, base + r as u32, n);
                        }
                        if *before == NONE {
                            m.append_children(body, &clones);
                        } else {
                            let b = node(handles, *before);
                            m.insert_nodes_before(b, &clones);
                        }
                        // The main window is a top-level `shp-window` of a block (5.3).
                        if window_el.is_none() {
                            let w = clones.iter().copied().find(|&c| m.element_name(c).is_some_and(|q| &*q.local == "shp-window"));
                            if let Some(w) = w {
                                *window_el = Some(w);
                                window_attr = true;
                            }
                        }
                    }
                    Op::Text { h, value } => {
                        let n = node(handles, *h);
                        match &m.doc.get_node(n).unwrap().data {
                            NodeData::Comment { .. } => {
                                let t = m.create_text_node(value);
                                if m.doc.get_node(n).unwrap().parent.is_some() {
                                    m.insert_nodes_before(n, &[t]);
                                }
                                m.remove_and_drop_node_with(n, &mut |d| {
                                    listeners.remove(&d);
                                });
                                set_handle(handles, *h, t);
                            }
                            NodeData::Text(_) => m.set_node_text(n, value),
                            _ => crate::roc::fatal("blitz applier: TEXT on an element"),
                        }
                    }
                    Op::Attr { h, name, value } => {
                        let n = node(handles, *h);
                        m.set_attribute(n, attr_name(name), value);
                        if Some(n) == *window_el {
                            window_attr = true;
                        }
                    }
                    Op::Prop { h, name, value } => {
                        let n = node(handles, *h);
                        let keep_editor = name == "value"
                            && m.doc.get_node(n).unwrap().element_data().and_then(|e| e.text_input_data()).is_some_and(|t| t.editor.text() == value.as_str());
                        if keep_editor {
                            if let Some(el) = m.doc.get_node_mut(n).unwrap().element_data_mut() {
                                el.attrs.set(attr_name(name), value);
                            }
                        } else {
                            m.set_attribute(n, attr_name(name), value);
                        }
                    }
                    Op::Bool { h, name, on } => {
                        let n = node(handles, *h);
                        if *on {
                            m.set_attribute(n, attr_name(name), "");
                        } else {
                            m.clear_attribute(n, attr_name(name));
                        }
                        if name == "checked" {
                            if let Some(el) = m.doc.get_node_mut(n).unwrap().element_data_mut() {
                                if el.checkbox_input_checked().is_some() {
                                    el.set_checkbox_input_checked(*on);
                                }
                            }
                        }
                    }
                    Op::On { h, event, block, handler } => {
                        let n = node(handles, *h);
                        let l = listeners.entry(n).or_default();
                        l.retain(|(e, _, _)| e != event);
                        l.push((event.clone(), *block, *handler));
                    }
                    Op::Move { first, last, before } => {
                        let list = range(&m.doc, node(handles, *first), node(handles, *last));
                        if *before == NONE {
                            m.append_children(body, &list);
                        } else {
                            let b = node(handles, *before);
                            m.insert_nodes_before(b, &list);
                        }
                    }
                    Op::Remove { first, last } => {
                        for n in range(&m.doc, node(handles, *first), node(handles, *last)) {
                            m.remove_and_drop_node_with(n, &mut |d| {
                                listeners.remove(&d);
                                if focus_value.as_ref().is_some_and(|f| f.0 == d) {
                                    *focus_value = None;
                                }
                                if *window_el == Some(d) {
                                    *window_el = None;
                                }
                            });
                        }
                    }
                    Op::Sub { .. } | Op::Unsub { .. } => {}
                }
            }
        }
        // Linked stylesheets and fonts were fetched synchronously from the embedded assets;
        // install them now.
        self.doc.handle_messages();
        if window_attr {
            self.read_window_attrs();
        }
    }

    /// `shp-window`'s `title`, `width`, `height` (the main window, 5.3).
    fn read_window_attrs(&mut self) {
        let Some(w) = self.window_el else { return };
        let Some(el) = self.doc.get_node(w).and_then(|n| n.element_data()) else { return };
        let title = el.attr(local_name!("title")).map(str::to_string);
        let width = el.attr(local_name!("width")).and_then(|v| v.parse::<f64>().ok());
        let height = el.attr(local_name!("height")).and_then(|v| v.parse::<f64>().ok());
        if let (Some(w), Some(h)) = (width, height) {
            self.window_size = Some((w, h));
        }
        if let Some(t) = title {
            self.shell.set_title(&t);
        }
    }

    // ------------------------------------------------------------ reading the DOM

    /// The canonical form of `<body>` (`runtime.js` `canon`): comments dropped, adjacent
    /// texts joined, attributes sorted; the children Blitz adds to void elements (the
    /// label text of `<input type=submit>`) are not part of the DOM the engine made.
    pub fn canon(&self) -> String {
        self.canon_of(self.body)
    }

    pub fn canon_of(&self, n: NodeId) -> String {
        let mut out = String::new();
        let mut text = String::new();
        let node = &self.doc.get_node(n).unwrap();
        for &c in node.children.iter() {
            let cn = &self.doc.get_node(c).unwrap();
            match &cn.data {
                NodeData::Text(t) => text.push_str(&t.content),
                NodeData::Element(el) => {
                    out.push_str(&esc(&text));
                    text.clear();
                    let tag = el.name.local.to_string();
                    let mut a: Vec<String> = el.attrs().iter().map(|at| format!("{}=\"{}\"", at.name.local, esc_attr(&at.value))).collect();
                    a.sort();
                    let mut open = vec![tag.clone()];
                    open.extend(a);
                    let inner = if VOID.contains(&tag.as_str()) { String::new() } else { self.canon_of(c) };
                    out.push_str(&format!("<{}>{inner}</{tag}>", open.join(" ")));
                }
                _ => {}
            }
        }
        out.push_str(&esc(&text));
        out
    }

    /// The elements matching a CSS selector, in document order.
    pub fn query_all(&self, sel: &str) -> Result<Vec<NodeId>, String> {
        self.doc.query_selector_all(sel).map(|v| v.to_vec()).map_err(|_| format!("not a selector: {sel}"))
    }

    pub fn get(&self, n: NodeId) -> &Node {
        &self.doc.get_node(n).unwrap()
    }

    pub fn text_content(&self, n: NodeId) -> String {
        self.doc.get_node(n).unwrap().text_content()
    }

    pub fn attr(&self, n: NodeId, name: &str) -> Option<String> {
        self.doc.get_node(n).unwrap().element_data().and_then(|e| e.attrs().iter().find(|a| &*a.name.local == name).map(|a| a.value.clone()))
    }

    pub fn tag(&self, n: NodeId) -> Option<String> {
        self.doc.get_node(n).unwrap().element_data().map(|e| e.name.local.to_string())
    }

    /// Resolve style and layout now (before reading rects or hit testing).
    pub fn resolve(&mut self) {
        self.doc.handle_messages();
        self.doc.resolve(0.0);
    }

    pub fn set_viewport(&mut self, w: u32, h: u32, scale: f32) {
        let scheme = self.doc.viewport().color_scheme;
        self.doc.set_viewport(Viewport::new(w, h, scale, scheme));
        self.dirty = true;
    }
}

/// The siblings from `first` to `last`, in order.
fn range(doc: &BaseDocument, first: NodeId, last: NodeId) -> Vec<NodeId> {
    let Some(p) = doc.get_node(first).unwrap().parent else { return vec![first] };
    let kids = &doc.get_node(p).unwrap().children;
    let a = kids.iter().position(|&c| c == first).unwrap_or_else(|| crate::roc::fatal("blitz applier: a range start is not under its parent"));
    let b = kids.iter().position(|&c| c == last).unwrap_or_else(|| crate::roc::fatal("blitz applier: a range ends under another parent"));
    kids[a..=b].to_vec()
}

/// Unescape the text of `<style>` (and `<script>`) elements of a parsed template.
fn unescape_raw_text(m: &mut blitz_dom::DocumentMutator<'_>, nodes: &[NodeId]) {
    for &n in nodes {
        let (raw, kids) = {
            let node = &m.doc.get_node(n).unwrap();
            let raw = node.element_data().is_some_and(|e| matches!(&*e.name.local, "style" | "script"));
            (raw, node.children.to_vec())
        };
        if raw {
            for k in kids {
                let fixed = m.doc.get_node(k).unwrap().text_data().filter(|t| t.content.contains('&')).map(|t| unescape(&t.content));
                if let Some(f) = fixed {
                    m.set_node_text(k, &f);
                }
            }
        } else {
            unescape_raw_text(m, &kids);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn view() -> BlitzView {
        BlitzView::new(HostShell::new(), 400, 300, 1.0)
    }

    #[test]
    fn clone_text_attr_remove() {
        let mut v = view();
        v.apply_all(&[
            Op::Template { id: 0, html: "<p class=\"a\"><!----></p><ul><li>x</li></ul>".into(), refs: vec![vec![0], vec![0, 0], vec![1]] },
            Op::Clone { tmpl: 0, base: 0, before: NONE },
            Op::Text { h: 1, value: "5 < 6".into() },
            Op::Attr { h: 0, name: "id".into(), value: "p".into() },
        ]);
        assert_eq!(v.canon(), "<p class=\"a\" id=\"p\">5 &lt; 6</p><ul><li>x</li></ul>");
        v.apply_all(&[Op::Remove { first: 0, last: 0 }]);
        assert_eq!(v.canon(), "<ul><li>x</li></ul>");
    }

    #[test]
    fn table_rows_and_style_text() {
        let mut v = view();
        v.apply_all(&[
            Op::Template { id: 0, html: "<tr><td>a</td></tr>".into(), refs: vec![vec![0]] },
            Op::Template { id: 1, html: "<style>a&gt;b{color:red}</style><table><tbody><!----></tbody></table>".into(), refs: vec![vec![1, 0, 0]] },
            Op::Clone { tmpl: 1, base: 0, before: NONE },
            Op::Clone { tmpl: 0, base: 1, before: 0 },
        ]);
        assert_eq!(v.canon(), "<style>a&gt;b{color:red}</style><table><tbody><tr><td>a</td></tr></tbody></table>");
        let s = v.query_all("style").unwrap()[0];
        assert_eq!(v.text_content(s), "a>b{color:red}");
    }

    #[test]
    fn move_and_bool_checked() {
        let mut v = view();
        v.apply_all(&[
            Op::Template { id: 0, html: "<input type=\"checkbox\"><b>1</b><i>2</i>".into(), refs: vec![vec![0], vec![1], vec![2]] },
            Op::Clone { tmpl: 0, base: 0, before: NONE },
            Op::Bool { h: 0, name: "checked".into(), on: true },
            Op::Move { first: 2, last: 2, before: 1 },
        ]);
        assert_eq!(v.canon(), "<input checked=\"\" type=\"checkbox\"></input><i>2</i><b>1</b>");
        let n = v.node_of(0).unwrap();
        assert_eq!(v.get(n).element_data().unwrap().checkbox_input_checked(), Some(true));
        v.apply_all(&[Op::Bool { h: 0, name: "checked".into(), on: false }]);
        assert_eq!(v.get(n).element_data().unwrap().checkbox_input_checked(), Some(false));
    }
}
