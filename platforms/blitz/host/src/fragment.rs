//! The one reader of the HTML the engine prints (XS1d): template HTML
//! (`hostlib/engine/compile.zig` `element`, `node`) and the static render (`View.render`,
//! `packages/core/View.roc` `render_at`, `open_tag`). Both appliers build their nodes with it:
//! the Blitz document (`blitzview.rs`, `BlitzSink`) and the text DOM (`opdom.rs`), so the two
//! cannot drift, and neither uses an HTML parser. **The reader makes exactly the nodes the
//! printer wrote**: no foster parenting, no implied end tags, no adoption agency, no RCDATA or
//! RAWTEXT states other than `style` and `script`, no `<template>` contents, no CR/LF or NUL
//! normalisation, no leading-newline drop. So the engine's ref paths name the nodes they were
//! counted for, wherever the view puts its markup (text in a `table`, `p` in `p`, `a` in `a`).
//! `runtime.js` `build` reads the same grammar on the web.
//!
//! The grammar (what the printer writes):
//!
//! | Construct | Printed as |
//! |---|---|
//! | Element | `<TAG` + attributes + `>` children `</TAG>` (TAG as the view has it) |
//! | Static attribute | ` NAME="VALUE"`; VALUE escapes `& < > "` as `&amp; &lt; &gt; &quot;` |
//! | Boolean attribute | ` NAME` (static render only) |
//! | Void element | `<TAG ...>`, no children, no end tag (`is_void`: by the ASCII-lowercased name, HTML only) |
//! | Text | `& < >` escaped; adjacent static texts are one node; empty text gives no node |
//! | Text hole, slot anchor | `<!---->` |
//! | Raw text | the children of `style` and `script` (`is_raw`: by the ASCII-lowercased name, HTML only) as they are, up to `</` and the name in any case |
//!
//! The reader is total: every input ends, every index is checked, nothing panics, one pass.
//! An unterminated tag, attribute value, comment or raw text ends at the end of the input; a
//! `<` at the end is an element with an empty name; a stray end tag at the top level closes
//! nothing. Names outside the grammar (XS1 (f): a tag or attribute name with whitespace, `>`,
//! `"`, `=`, `<` or `/`) still give a tree, which can differ from the engine's count; the
//! appliers' ref walk (`resolve`) then names the template in a fatal error, never an index
//! panic.
//!
//! The tree rules are `runtime.js`'s, so all hosts make the same DOM: the namespace of an
//! element (`Ns`), names folded to ASCII lowercase on HTML elements (`element_name`,
//! `attr_name`; `createElement` and `setAttribute` fold them), `xlink:NAME` in the xlink
//! namespace, and a repeated attribute keeping its last value at its first place.

use std::borrow::Cow;

/// The namespace of an element (`runtime.js` `childNs`).
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Ns {
    Html,
    Svg,
    Math,
}

impl Ns {
    /// The namespace of a child element of an element `local` in `self`: SVG in SVG and
    /// MathML in MathML, except in the elements whose children are HTML again (SVG's HTML
    /// integration points `foreignObject desc title`, MathML's text integration points
    /// `mi mo mn ms mtext`).
    pub fn child_of(self, local: &str) -> Ns {
        match self {
            Ns::Svg if !matches!(local, "foreignObject" | "desc" | "title") => Ns::Svg,
            Ns::Math if !matches!(local, "mi" | "mo" | "mn" | "ms" | "mtext") => Ns::Math,
            _ => Ns::Html,
        }
    }

    /// The namespace of a new element `tag` whose place gives `inherited`: `svg` is SVG,
    /// `math` is MathML, anything else `inherited` (`runtime.js` `build`).
    pub fn of(tag: &str, inherited: Ns) -> Ns {
        match tag {
            "svg" => Ns::Svg,
            "math" => Ns::Math,
            _ => inherited,
        }
    }
}

/// The engine's void elements (`compile.zig` `isVoid`): no children, no end tag.
pub const VOID: [&str; 12] = ["area", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr"];

/// A void element: the printer writes no children and no end tag. By the ASCII-lowercased
/// name, in HTML only, as `compile.zig` `isVoid` and `View.is_void_in` decide it. The printers
/// and this pair (`is_void`, `is_raw`) change together, so the printer and every reader agree.
pub fn is_void(ns: Ns, tag: &str) -> bool {
    ns == Ns::Html && VOID.iter().any(|v| v.eq_ignore_ascii_case(tag))
}

/// A raw text element: the printer writes its text as it is, up to its end tag
/// (`compile.zig` `rawOf`): `style` and `script` by the ASCII-lowercased name, in HTML only
/// (see `is_void`). Its text never holds `</` and its name in any case (`compile.zig`
/// `endsRaw`), so the first such bytes are its end tag.
pub fn is_raw(ns: Ns, tag: &str) -> bool {
    ns == Ns::Html && (tag.eq_ignore_ascii_case("style") || tag.eq_ignore_ascii_case("script"))
}

/// The offset of the first `needle` in `hay`, in any ASCII case, with no copy: the reader stays
/// one pass over the input however many raw text elements it has. `needle` is ASCII (`</` and
/// a raw text tag), so the offset is a char boundary.
fn find_ignore_ascii_case(hay: &[u8], needle: &[u8]) -> Option<usize> {
    hay.windows(needle.len()).position(|w| w.eq_ignore_ascii_case(needle))
}

/// An attribute name after the tree rules: in the xlink namespace (`xlink:NAME`, `local` is
/// NAME) or in none.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AttrName<'a> {
    pub xlink: bool,
    pub local: Cow<'a, str>,
}

impl AttrName<'_> {
    /// The name as an attribute list without namespaces writes it (`xlink:href`).
    pub fn qualified(&self) -> Cow<'_, str> {
        if self.xlink { Cow::Owned(format!("xlink:{}", self.local)) } else { Cow::Borrowed(&self.local) }
    }
}

fn lower(s: &str) -> Cow<'_, str> {
    if s.bytes().any(|b| b.is_ascii_uppercase()) { Cow::Owned(s.to_ascii_lowercase()) } else { Cow::Borrowed(s) }
}

/// The name of an attribute `name` on an element of namespace `ns`, for the builder and for
/// the ATTR, PROP and BOOL ops of both appliers (`runtime.js` `setAttribute`,
/// `setAttributeNS`): `xlink:NAME` is NAME in the xlink namespace; any other name is folded
/// to ASCII lowercase on an HTML element and kept as it is on a foreign one.
pub fn attr_name(ns: Ns, name: &str) -> AttrName<'_> {
    match name.strip_prefix("xlink:") {
        Some(local) => AttrName { xlink: true, local: Cow::Borrowed(local) },
        None if ns == Ns::Html => AttrName { xlink: false, local: lower(name) },
        None => AttrName { xlink: false, local: Cow::Borrowed(name) },
    }
}

/// The local name of an element `tag` of namespace `ns` (`createElement` folds HTML names to
/// ASCII lowercase; `createElementNS` keeps foreign ones).
pub fn element_name(ns: Ns, tag: &str) -> Cow<'_, str> {
    if ns == Ns::Html { lower(tag) } else { Cow::Borrowed(tag) }
}

/// What the reader builds into: a sink creates nodes and appends them.
pub trait Sink {
    type Node: Copy;
    /// A new element `name` (after `element_name`) with its attributes (after `attr_name`, no
    /// name twice, values decoded).
    fn element(&mut self, ns: Ns, name: &str, attrs: Vec<(AttrName<'_>, String)>) -> Self::Node;
    fn text(&mut self, text: &str) -> Self::Node;
    fn comment(&mut self, text: &str) -> Self::Node;
    /// Append `child` to `parent` (never a void element).
    fn append(&mut self, parent: Self::Node, child: Self::Node);
}

/// The four references the printer writes, decoded in one pass; any other `&` stays.
fn decode(t: &str) -> Cow<'_, str> {
    if !t.contains('&') {
        return Cow::Borrowed(t);
    }
    let mut out = String::with_capacity(t.len());
    let mut rest = t;
    while let Some(j) = rest.find('&') {
        out.push_str(&rest[..j]);
        rest = &rest[j..];
        let (c, n) = if rest.starts_with("&amp;") {
            ('&', 5)
        } else if rest.starts_with("&lt;") {
            ('<', 4)
        } else if rest.starts_with("&gt;") {
            ('>', 4)
        } else if rest.starts_with("&quot;") {
            ('"', 6)
        } else {
            ('&', 1)
        };
        out.push(c);
        rest = &rest[n..];
    }
    out.push_str(rest);
    Cow::Owned(out)
}

/// After the next `>` from `from`, or the end.
fn after_gt(html: &str, from: usize) -> usize {
    html[from..].find('>').map_or(html.len(), |j| from + j + 1)
}

/// An open element: its node, namespace and printed tag.
struct Open<'h, N> {
    node: N,
    ns: Ns,
    tag: &'h str,
}

/// The top-level nodes `html` makes when its top elements are in `ns` (the namespace a child
/// of the insertion parent gets). Total: every input ends, nothing panics; one pass over the
/// bytes (every delimiter is ASCII, so every slice is on a UTF-8 boundary) and no recursion.
pub fn build<S: Sink>(sink: &mut S, html: &str, ns: Ns) -> Vec<S::Node> {
    let b = html.as_bytes();
    let n = b.len();
    let mut tops = Vec::new();
    let mut stack: Vec<Open<'_, S::Node>> = Vec::new();
    let mut i = 0;
    while i < n {
        let into = stack.last().map(|o| o.node);
        let made = if let Some(o) = stack.last().filter(|o| is_raw(o.ns, o.tag)) {
            // Raw text: as it is up to the end tag, no references decoded; then the end tag.
            let (node, close) = (o.node, format!("</{}", o.tag));
            let end = find_ignore_ascii_case(&html.as_bytes()[i..], close.as_bytes()).map_or(n, |j| i + j);
            if end > i {
                let t = sink.text(&html[i..end]);
                sink.append(node, t);
            }
            stack.pop();
            i = after_gt(html, end);
            None
        } else if b[i] != b'<' {
            let end = html[i..].find('<').map_or(n, |j| i + j);
            let t = sink.text(&decode(&html[i..end]));
            i = end;
            Some(t)
        } else if html[i..].starts_with("<!--") {
            let (end, next) = html[i + 4..].find("-->").map_or((n, n), |j| (i + 4 + j, i + 7 + j));
            let c = sink.comment(&html[i + 4..end]);
            i = next;
            Some(c)
        } else if b.get(i + 1) == Some(&b'/') {
            // An end tag closes the open element (a stray one at the top level, nothing).
            stack.pop();
            i = after_gt(html, i);
            None
        } else {
            i += 1;
            let start = i;
            while i < n && !b[i].is_ascii_whitespace() && b[i] != b'>' {
                i += 1;
            }
            let tag = &html[start..i];
            let ens = Ns::of(tag, stack.last().map_or(ns, |o| o.ns.child_of(o.tag)));
            let mut attrs: Vec<(AttrName<'_>, String)> = Vec::new();
            // Attributes while white space comes first: a name, then a value only after `="`.
            // Anything else (a `=` with no `"`, an empty name) ends the list.
            loop {
                let ws = i;
                while i < n && b[i].is_ascii_whitespace() {
                    i += 1;
                }
                if i == ws || i >= n || b[i] == b'>' {
                    break;
                }
                let s = i;
                while i < n && !b[i].is_ascii_whitespace() && b[i] != b'=' && b[i] != b'>' {
                    i += 1;
                }
                if i == s {
                    break;
                }
                let name = attr_name(ens, &html[s..i]);
                let mut value = String::new();
                if html[i..].starts_with("=\"") {
                    let vs = i + 2;
                    let ve = html[vs..].find('"').map_or(n, |j| vs + j);
                    value = decode(&html[vs..ve]).into_owned();
                    i = (ve + 1).min(n);
                }
                match attrs.iter_mut().find(|(a, _)| *a == name) {
                    Some(slot) => slot.1 = value,
                    None => attrs.push((name, value)),
                }
            }
            i = after_gt(html, i);
            let el = sink.element(ens, &element_name(ens, tag), attrs);
            if let Some(p) = into {
                sink.append(p, el);
            } else {
                tops.push(el);
            }
            if !is_void(ens, tag) {
                stack.push(Open { node: el, ns: ens, tag });
            }
            None
        };
        if let Some(c) = made {
            match into {
                Some(p) => sink.append(p, c),
                None => tops.push(c),
            }
        }
    }
    tops
}

/// The node a ref path names from a clone's top nodes (`path[0]` picks the top node, each
/// next step a child): None for an empty path or a step past the nodes there. `children`
/// gives a node's children (None: a node that is not there).
pub fn resolve<'a, N: Copy + 'a>(tops: &[N], path: &[u32], children: impl Fn(N) -> Option<&'a [N]>) -> Option<N> {
    let (first, rest) = path.split_first()?;
    let mut n = *tops.get(*first as usize)?;
    for &ix in rest {
        n = *children(n)?.get(ix as usize)?;
    }
    Some(n)
}

/// The fatal message of a ref that names no node: who applies, the engine's template id, the
/// ref and its path, how many top nodes the HTML made, and the HTML's first 200 bytes.
pub fn ref_miss(who: &str, tmpl: u32, r: usize, path: &[u32], html: &str, tops: usize) -> String {
    let mut cut = html.len().min(200);
    while !html.is_char_boundary(cut) {
        cut -= 1;
    }
    let more = if cut < html.len() { " ..." } else { "" };
    format!(
        "{who}: template {tmpl}: ref {r} (path {path:?}) names no node: the template's HTML makes {tops} top nodes; HTML: {}{more}",
        html[..cut].escape_debug()
    )
}

/// Test helpers shared by the sinks' tests (fragment.rs, opdom.rs, blitzview.rs): a canonical
/// dump of a built tree, the printed cases, and a port of the engine's printer for random
/// view trees. Test-only: not in any build of the host.
#[cfg(test)]
pub mod testing {
    use super::*;

    /// A node as the dump sees it.
    pub enum View<N> {
        Element { ns: Ns, name: String, attrs: Vec<(String, String)>, kids: Vec<N> },
        Text(String),
        Comment(String),
    }

    /// `<NAME a="v">kids</>` (NAME with `svg:` or `math:` for foreign elements; attributes in
    /// their order, `xlink:` for the xlink namespace), texts as `"..."`, comments `<!--..-->`.
    pub fn dump<N: Copy>(nodes: &[N], view: &impl Fn(N) -> View<N>) -> String {
        let mut out = String::new();
        // No recursion: a deep tree is dumped too.
        let mut work: Vec<Result<N, ()>> = nodes.iter().rev().map(|&n| Ok(n)).collect();
        while let Some(w) = work.pop() {
            let Ok(n) = w else {
                out.push_str("</>");
                continue;
            };
            match view(n) {
                View::Text(t) => out.push_str(&format!("{t:?}")),
                View::Comment(t) => out.push_str(&format!("<!--{t}-->")),
                View::Element { ns, name, attrs, kids } => {
                    let p = match ns {
                        Ns::Html => "",
                        Ns::Svg => "svg:",
                        Ns::Math => "math:",
                    };
                    out.push_str(&format!("<{p}{name}"));
                    for (k, v) in attrs {
                        out.push_str(&format!(" {k}={v:?}"));
                    }
                    out.push('>');
                    work.push(Err(()));
                    work.extend(kids.iter().rev().map(|&k| Ok(k)));
                }
            }
        }
        out
    }

    /// The plain sink of the reader's own tests.
    #[derive(Default)]
    pub struct Tree {
        pub nodes: Vec<(View<usize>, Option<usize>)>,
    }

    impl Sink for Tree {
        type Node = usize;
        fn element(&mut self, ns: Ns, name: &str, attrs: Vec<(AttrName<'_>, String)>) -> usize {
            let attrs = attrs.iter().map(|(a, v)| (a.qualified().into_owned(), v.clone())).collect();
            self.nodes.push((View::Element { ns, name: name.into(), attrs, kids: Vec::new() }, None));
            self.nodes.len() - 1
        }
        fn text(&mut self, text: &str) -> usize {
            self.nodes.push((View::Text(text.into()), None));
            self.nodes.len() - 1
        }
        fn comment(&mut self, text: &str) -> usize {
            self.nodes.push((View::Comment(text.into()), None));
            self.nodes.len() - 1
        }
        fn append(&mut self, parent: usize, child: usize) {
            self.nodes[child].1 = Some(parent);
            if let View::Element { kids, .. } = &mut self.nodes[parent].0 {
                kids.push(child);
            }
        }
    }

    impl Tree {
        pub fn view(&self, n: usize) -> View<usize> {
            match &self.nodes[n].0 {
                View::Element { ns, name, attrs, kids } => View::Element { ns: *ns, name: name.clone(), attrs: attrs.clone(), kids: kids.clone() },
                View::Text(t) => View::Text(t.clone()),
                View::Comment(t) => View::Comment(t.clone()),
            }
        }
        pub fn kids(&self, n: usize) -> Option<&[usize]> {
            match &self.nodes.get(n)?.0 {
                View::Element { kids, .. } => Some(kids),
                _ => Some(&[]),
            }
        }
    }

    /// `html` built in `ns` on the plain sink, dumped.
    pub fn tree_dump(html: &str, ns: Ns) -> String {
        let mut t = Tree::default();
        let tops = build(&mut t, html, ns);
        dump(&tops, &|n| t.view(n))
    }

    /// What a ref names, for the cases: an element's dump head (`<td id="t">` style: the name
    /// and its `id`), a text's `"..."`, a comment's `<!---->`.
    pub fn named<N: Copy>(view: &impl Fn(N) -> View<N>, n: N) -> String {
        match view(n) {
            View::Element { ns, name, attrs, .. } => {
                let p = match ns {
                    Ns::Html => "",
                    Ns::Svg => "svg:",
                    Ns::Math => "math:",
                };
                match attrs.iter().find(|(k, _)| k == "id") {
                    Some((_, v)) => format!("{p}{name}#{v}"),
                    None => format!("{p}{name}"),
                }
            }
            View::Text(t) => format!("{t:?}"),
            View::Comment(t) => format!("<!--{t}-->"),
        }
    }

    /// A printed case: the HTML as the engine prints it (in `ns`), the tree it makes (dump),
    /// and ref paths with the node each names (`named`).
    pub struct Case {
        pub name: &'static str,
        pub ns: Ns,
        pub html: &'static str,
        pub tree: &'static str,
        pub refs: &'static [(&'static [u32], &'static str)],
    }

    /// The xs1g cases (a to i) and the parser rules a builder must not apply (j to v), as
    /// the engine prints their views: each tree is the view's own nesting.
    pub const CASES: &[Case] = &[
        Case {
            name: "a: span in table",
            ns: Ns::Html,
            html: r#"<div id="r"><table><span id="t"><!----></span></table><b id="after"><!----></b></div>"#,
            tree: r#"<div id="r"><table><span id="t"><!----></></><b id="after"><!----></></>"#,
            refs: &[(&[0, 0, 0], "span#t"), (&[0, 0, 0, 0], "<!---->"), (&[0, 1], "b#after"), (&[0, 1, 0], "<!---->")],
        },
        Case {
            name: "b1: text and a hole in table",
            ns: Ns::Html,
            html: r#"<div id="r"><table>X<!----><tbody><tr><td id="t">c</td></tr></tbody></table><b id="after"><!----></b></div>"#,
            tree: r#"<div id="r"><table>"X"<!----><tbody><tr><td id="t">"c"</></></></><b id="after"><!----></></>"#,
            refs: &[(&[0, 0, 1], "<!---->"), (&[0, 0, 2, 0, 0], "td#t"), (&[0, 1, 0], "<!---->")],
        },
        Case {
            name: "b2: text and a hole in tr",
            ns: Ns::Html,
            html: r#"<div id="r"><table><tr>X<!----><td id="t">c</td></tr></table><b id="after"><!----></b></div>"#,
            tree: r#"<div id="r"><table><tr>"X"<!----><td id="t">"c"</></></><b id="after"><!----></></>"#,
            refs: &[(&[0, 0, 0, 1], "<!---->"), (&[0, 0, 0, 2], "td#t"), (&[0, 1, 0], "<!---->")],
        },
        Case {
            name: "c: div in select",
            ns: Ns::Html,
            html: r#"<select><div id="t"><!----></div><option>o</option></select>"#,
            tree: r#"<select><div id="t"><!----></><option>"o"</></>"#,
            refs: &[(&[0, 0], "div#t"), (&[0, 0, 0], "<!---->"), (&[0, 1, 0], "\"o\"")],
        },
        Case {
            name: "d: tr outside a table",
            ns: Ns::Html,
            html: r#"<div><tr id="t"><td><!----></td></tr></div>"#,
            tree: r#"<div><tr id="t"><td><!----></></></>"#,
            refs: &[(&[0, 0], "tr#t"), (&[0, 0, 0, 0], "<!---->")],
        },
        Case {
            name: "e: td outside a table",
            ns: Ns::Html,
            html: r#"<div><td id="t"><!----></td></div>"#,
            tree: r#"<div><td id="t"><!----></></>"#,
            refs: &[(&[0, 0], "td#t"), (&[0, 0, 0], "<!---->")],
        },
        Case {
            name: "f: option outside a select",
            ns: Ns::Html,
            html: r#"<div><option id="t"><!----></option></div>"#,
            tree: r#"<div><option id="t"><!----></></>"#,
            refs: &[(&[0, 0], "option#t"), (&[0, 0, 0], "<!---->")],
        },
        Case {
            name: "g: p in p",
            ns: Ns::Html,
            html: r#"<p><p id="t"><!----></p></p><b id="after"><!----></b>"#,
            tree: r#"<p><p id="t"><!----></></><b id="after"><!----></>"#,
            refs: &[(&[0, 0], "p#t"), (&[0, 0, 0], "<!---->"), (&[1, 0], "<!---->")],
        },
        Case {
            name: "h: a in a",
            ns: Ns::Html,
            html: r##"<a href="#x"><a id="t" href="#y"><!----></a></a><b id="after"><!----></b>"##,
            tree: r##"<a href="#x"><a id="t" href="#y"><!----></></><b id="after"><!----></>"##,
            refs: &[(&[0, 0], "a#t"), (&[0, 0, 0], "<!---->"), (&[1], "b#after")],
        },
        Case {
            name: "i: a well-formed table",
            ns: Ns::Html,
            html: r#"<table><tbody><tr><td id="t"><!----></td></tr></tbody></table>"#,
            tree: r#"<table><tbody><tr><td id="t"><!----></></></></>"#,
            refs: &[(&[0, 0, 0, 0], "td#t"), (&[0, 0, 0, 0, 0], "<!---->")],
        },
        Case {
            name: "j: div in p (an implied end tag)",
            ns: Ns::Html,
            html: r#"<p><div id="t"><!----></div></p><b id="after"><!----></b>"#,
            tree: r#"<p><div id="t"><!----></></><b id="after"><!----></>"#,
            refs: &[(&[0, 0], "div#t"), (&[0, 0, 0], "<!---->"), (&[1, 0], "<!---->")],
        },
        Case {
            name: "k: text in a table before two siblings",
            ns: Ns::Html,
            html: r#"<div><table>X</table><i>i</i><b id="t"><!----></b></div>"#,
            tree: r#"<div><table>"X"</><i>"i"</><b id="t"><!----></></>"#,
            refs: &[(&[0, 2], "b#t"), (&[0, 2, 0], "<!---->")],
        },
        Case {
            name: "l: p in a (the adoption agency)",
            ns: Ns::Html,
            html: r#"<a id="a"><p id="t">x<!----></p></a>"#,
            tree: r#"<a id="a"><p id="t">"x"<!----></></>"#,
            refs: &[(&[0, 0], "p#t"), (&[0, 0, 1], "<!---->")],
        },
        Case {
            name: "m: li in li",
            ns: Ns::Html,
            html: r#"<ul><li><li id="t"><!----></li></li></ul>"#,
            tree: r#"<ul><li><li id="t"><!----></></></>"#,
            refs: &[(&[0, 0, 0], "li#t"), (&[0, 0, 0, 0], "<!---->")],
        },
        Case {
            name: "n: div in svg (no breakout)",
            ns: Ns::Html,
            html: r#"<svg><div id="t"><!----></div><g id="g"></g></svg>"#,
            tree: r#"<svg:svg><svg:div id="t"><!----></><svg:g id="g"></></>"#,
            refs: &[(&[0, 0], "svg:div#t"), (&[0, 0, 0], "<!---->"), (&[0, 1], "svg:g#g")],
        },
        Case {
            name: "o: title and textarea with a hole between texts (no RCDATA)",
            ns: Ns::Html,
            html: r#"<title>Todos (<!---->)</title><textarea id="t">a<!---->b</textarea>"#,
            tree: r#"<title>"Todos ("<!---->")"</><textarea id="t">"a"<!---->"b"</>"#,
            refs: &[(&[0, 1], "<!---->"), (&[0, 2], "\")\""), (&[1, 1], "<!---->")],
        },
        Case {
            name: "p: template with a hole",
            ns: Ns::Html,
            html: r#"<template id="t"><b><!----></b></template>"#,
            tree: r#"<template id="t"><b><!----></></>"#,
            refs: &[(&[0, 0], "b"), (&[0, 0, 0], "<!---->")],
        },
        Case {
            name: "q: pre with a leading newline",
            ns: Ns::Html,
            html: "<pre id=\"t\">\nx<!----></pre>",
            tree: "<pre id=\"t\">\"\\nx\"<!----></>",
            refs: &[(&[0, 0], "\"\\nx\""), (&[0, 1], "<!---->")],
        },
        Case {
            name: "r: p with a CR LF text",
            ns: Ns::Html,
            html: "<p id=\"t\">a\r\nb<!----></p>",
            tree: "<p id=\"t\">\"a\\r\\nb\"<!----></>",
            refs: &[(&[0, 0], "\"a\\r\\nb\""), (&[0, 1], "<!---->")],
        },
        Case {
            name: "s: SVG style with a > b (escaped text, no raw text in SVG)",
            ns: Ns::Html,
            html: r#"<svg><style>a>b{c:&lt;}</style><g id="t"><!----></g></svg>"#,
            tree: r#"<svg:svg><svg:style>"a>b{c:<}"</><svg:g id="t"><!----></></>"#,
            refs: &[(&[0, 0, 0], "\"a>b{c:<}\""), (&[0, 1], "svg:g#t"), (&[0, 1, 0], "<!---->")],
        },
        Case {
            name: "t: xlink:href on use",
            ns: Ns::Svg,
            html: r##"<use id="t" xlink:href="#a"></use>"##,
            tree: r##"<svg:use id="t" xlink:href="#a"></>"##,
            refs: &[(&[0], "svg:use#t")],
        },
        Case {
            name: "u: input, void (the engine skips its children)",
            ns: Ns::Html,
            html: r#"<div><input id="t" type="checkbox" checked=""><!----></div>"#,
            tree: r#"<div><input id="t" type="checkbox" checked=""></><!----></>"#,
            refs: &[(&[0, 0], "input#t"), (&[0, 1], "<!---->")],
        },
        Case {
            name: "v: plaintext, then a sibling",
            ns: Ns::Html,
            html: r#"<div><plaintext>a</plaintext><b id="t"><!----></b></div>"#,
            tree: r#"<div><plaintext>"a"</><b id="t"><!----></></>"#,
            refs: &[(&[0, 1], "b#t"), (&[0, 1, 0], "<!---->")],
        },
        Case {
            name: "w: names folded on HTML elements, kept on SVG ones",
            ns: Ns::Html,
            html: r#"<DIV ID="t" tabIndex="1"><svg viewBox="0 0 1 1"><foreignObject><P Class="c"></P></foreignObject></svg></DIV>"#,
            tree: r#"<div id="t" tabindex="1"><svg:svg viewBox="0 0 1 1"><svg:foreignObject><p class="c"></></></></>"#,
            refs: &[(&[0], "div#t"), (&[0, 0, 0], "svg:foreignObject"), (&[0, 0, 0, 0], "p")],
        },
        Case {
            name: "x: math and its text integration point",
            ns: Ns::Html,
            html: r#"<math><mi><b id="t">x</b></mi><mo>+</mo></math>"#,
            tree: r#"<math:math><math:mi><b id="t">"x"</></><math:mo>"+"</></>"#,
            refs: &[(&[0, 0, 0], "b#t"), (&[0, 1], "math:mo")],
        },
        Case {
            name: "y: the four references, others kept",
            ns: Ns::Html,
            html: r#"<p title="a&quot;b&amp;c&lt;&gt;">&amp;lt; &lt;&gt;&quot; &nbsp; &</p>"#,
            tree: r#"<p title="a\"b&c<>">"&lt; <>\" &nbsp; &"</>"#,
            refs: &[(&[0, 0], "\"&lt; <>\\\" &nbsp; &\"")],
        },
        Case {
            name: "z: a repeated attribute keeps its last value at its first place",
            ns: Ns::Html,
            html: r#"<p a="1" b="2" A="3"></p>"#,
            tree: r#"<p a="3" b="2"></>"#,
            refs: &[(&[0], "p")],
        },
    ];

    /// XS1 (d) vectors: void and raw text by the ASCII-lowercased name, in HTML only, so `BR`
    /// and `IMG` are void, `STYLE` is raw text, and an SVG or MathML `style` or `script` is
    /// neither.
    pub const XS1D_VECTORS: &[(Ns, &str, &str)] = &[
        (Ns::Html, "<BR>x", r#"<br></>"x""#),
        (Ns::Html, "<IMG>x", r#"<img></>"x""#),
        (Ns::Html, "<STYLE>a&lt;b</STYLE>", r#"<style>"a&lt;b"</>"#),
        // The end tag in a different case from the start tag still ends the raw text.
        (Ns::Html, "<style>a</STYLE>b", r#"<style>"a"</>"b""#),
        (Ns::Html, "<SCRIPT>a</script>b", r#"<script>"a"</>"b""#),
        (Ns::Svg, "<style>a&lt;b</style><g></g>", r#"<svg:style>"a<b"</><svg:g></>"#),
        (Ns::Svg, "<script>if (a&lt;b) {}</script><g></g>", r#"<svg:script>"if (a<b) {}"</><svg:g></>"#),
    ];

    /// The XS1 (f) payloads (`.tmp/xs1f-probe/probe.rs`) as the engine prints them, and the
    /// tree each makes (pinned: a change of the reader shows here).
    pub const PAYLOADS: &[(&str, &str)] = &[
        ("<a>b>t</a>b>", r#"<a>"b>t"</>"b>""#),
        ("<a\"b>t</a\"b>", r#"<a"b>"t"</>"#),
        (r#"<div x>y="v">t</div>"#, r#"<div x="">"y=\"v\">t"</>"#),
        (r#"<input x>y="v">"#, r#"<input x=""></>"y=\"v\">""#),
        (r#"<div x"y="v">t</div>"#, r#"<div x"y="v">"t"</>"#),
        (r#"<input x"y="v">"#, r#"<input x"y="v"></>"#),
        (r#"<div x=y="v">t</div>"#, r#"<div x="">"t"</>"#),
        (r#"<input x=y="v">"#, r#"<input x=""></>"#),
        (r#"<div x="="v">t</div>"#, r#"<div x="=">"t"</>"#),
        (r#"<input x="="v">"#, r#"<input x="="></>"#),
        (r#"<div title="a&quot;b">t</div>"#, r#"<div title="a\"b">"t"</>"#),
        ("<div x>y></div>", r#"<div x="">"y>"</>"#),
        ("<input x>y>", r#"<input x=""></>"y>""#),
        (r#"<div x"y></div>"#, r#"<div x"y=""></>"#),
        (r#"<div x=y></div>"#, r#"<div x=""></>"#),
        (r#"<div x="></div>"#, r#"<div x="></div>"></>"#),
        (r#"<input x=">"#, r#"<input x=">"></>"#),
        ("<a><!-->t</a><!-->", r#"<a><!-->t</a><!--></>"#),
        (r#"<div x><!--="v">t</div>"#, r#"<div x=""><!--="v">t</div>--></>"#),
        (r#"<div x="=" y=">t</div>"#, r#"<div x="=" y=">t</div>"></>"#),
        (r#"<input x="=" y=">"#, r#"<input x="=" y=">"></>"#),
        (r#"<input x="></input x=">"#, r#"<input x="></input x="></>"#),
        ("<a<></a<>", "<a<></>"),
        (r#"<x" =">t</x" =">"#, r#"<x">"t"</>"#),
    ];

    /// A random view tree for the round trip: tags, static attributes, texts and holes.
    #[derive(Clone, Debug)]
    pub enum Gen {
        El(String, Vec<(String, String)>, Vec<Gen>),
        Text(String),
        Hole,
    }

    /// A small fixed LCG (no dependency; the same sequence on every run).
    pub struct Lcg(pub u64);
    impl Lcg {
        pub fn next(&mut self) -> u64 {
            self.0 = self.0.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
            self.0 >> 33
        }
        pub fn below(&mut self, n: usize) -> usize {
            (self.next() % n as u64) as usize
        }
    }

    pub const GEN_TAGS: &[&str] = &[
        "table", "tbody", "tr", "td", "span", "p", "a", "div", "li", "select", "option", "svg", "foreignObject", "math", "mi", "style", "script", "input", "textarea", "title",
        "template", "pre", "plaintext", "Div", "BR", "STYLE", "Script", "IMG",
    ];

    fn gen_text(r: &mut Lcg, raw: bool) -> String {
        let parts: &[&str] = &["a", "b", " ", "&", "<", ">", "\"", "\r\n", "\n", "x;", "é"];
        let mut s = String::new();
        for _ in 0..r.below(5) {
            s.push_str(parts[r.below(parts.len())]);
        }
        // Raw text never holds its parent's end tag (a grammar ambiguity of the printer).
        if raw { s.replace("</", "<_") } else { s }
    }

    /// A tree of at most `depth` levels; raw text elements get only texts.
    pub fn random_view(r: &mut Lcg, depth: usize, raw: bool) -> Gen {
        if raw {
            return Gen::Text(gen_text(r, true));
        }
        match r.below(if depth == 0 { 2 } else { 5 }) {
            0 => Gen::Text(gen_text(r, false)),
            1 => Gen::Hole,
            _ => {
                let tag = GEN_TAGS[r.below(GEN_TAGS.len())].to_string();
                let names = ["id", "class", "data-x", "Title", "xlink:href", "viewBox"];
                let mut attrs: Vec<(String, String)> = Vec::new();
                for _ in 0..r.below(3) {
                    let k = names[r.below(names.len())].to_string();
                    if !attrs.iter().any(|(a, _)| a.eq_ignore_ascii_case(&k)) {
                        attrs.push((k, gen_text(r, false)));
                    }
                }
                let raw = tag.eq_ignore_ascii_case("style") || tag.eq_ignore_ascii_case("script");
                let kids = (0..r.below(4)).map(|_| random_view(r, depth - 1, raw)).collect();
                Gen::El(tag, attrs, kids)
            }
        }
    }

    fn esc(t: &str, attr: bool) -> String {
        let t = t.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;");
        if attr { t.replace('"', "&quot;") } else { t }
    }

    /// A port of the engine's printer (`compile.zig` `node`, `element`) in a place of namespace
    /// `ns`: attributes escaped, texts escaped (raw in HTML `style` and `script`), a hole
    /// `<!---->`, void children skipped.
    pub fn print(g: &[Gen], ns: Ns, raw: bool, out: &mut String) {
        for n in g {
            match n {
                Gen::Text(t) => out.push_str(&if raw { t.clone() } else { esc(t, false) }),
                Gen::Hole => out.push_str("<!---->"),
                Gen::El(tag, attrs, kids) => {
                    let ens = Ns::of(tag, ns);
                    out.push_str(&format!("<{tag}"));
                    for (k, v) in attrs {
                        out.push_str(&format!(" {k}=\"{}\"", esc(v, true)));
                    }
                    out.push('>');
                    if !is_void(ens, tag) {
                        print(kids, ens.child_of(tag), is_raw(ens, tag), out);
                        out.push_str(&format!("</{tag}>"));
                    }
                }
            }
        }
    }

    /// The tree the printer wrote, as `dump` writes it: adjacent texts one node, empty texts
    /// none, a hole a comment, void children skipped, the namespaces and names of the tree
    /// rules.
    pub fn printed(g: &[Gen], ns: Ns, out: &mut String) {
        let mut text: Option<String> = None;
        let flush = |text: &mut Option<String>, out: &mut String| {
            if let Some(t) = text.take() {
                out.push_str(&format!("{t:?}"));
            }
        };
        for n in g {
            match n {
                Gen::Text(t) if t.is_empty() => {}
                Gen::Text(t) => text.get_or_insert_with(String::new).push_str(t),
                Gen::Hole => {
                    flush(&mut text, out);
                    out.push_str("<!---->");
                }
                Gen::El(tag, attrs, kids) => {
                    flush(&mut text, out);
                    let ens = Ns::of(tag, ns);
                    let p = match ens {
                        Ns::Html => "",
                        Ns::Svg => "svg:",
                        Ns::Math => "math:",
                    };
                    out.push_str(&format!("<{p}{}", element_name(ens, tag)));
                    for (k, v) in attrs {
                        out.push_str(&format!(" {}={v:?}", attr_name(ens, k).qualified()));
                    }
                    out.push('>');
                    if !is_void(ens, tag) {
                        printed(kids, ens.child_of(tag), out);
                    }
                    out.push_str("</>");
                }
            }
        }
        flush(&mut text, out);
    }

    /// The 18,720 inputs of the XS1 (f) probe's search: a tag or one attribute name from `x`
    /// and 1 to 4 bytes of `a " = > < ! - space`, values `v` and ` y=`, in four forms.
    pub fn names_search() -> Vec<String> {
        let alpha = ['a', '"', '=', '>', '<', '!', '-', ' '];
        let mut words = vec![String::new()];
        let mut all = Vec::new();
        for _ in 0..4 {
            let next: Vec<String> = words.iter().flat_map(|w| alpha.iter().map(move |c| format!("{w}{c}"))).collect();
            all.extend(next.iter().cloned());
            words = next;
        }
        let el = |tag: &str, attrs: &[(&str, &str)], text: &str| {
            let mut s = format!("<{tag}");
            for (k, v) in attrs {
                s.push_str(&format!(" {k}=\"{}\"", esc(v, true)));
            }
            s.push('>');
            if !VOID.contains(&tag) {
                s.push_str(text);
                s.push_str(&format!("</{tag}>"));
            }
            s
        };
        let mut out = Vec::new();
        for w in &all {
            let w = format!("x{w}");
            out.push(el(&w, &[], "t"));
            out.push(el("div", &[(&w, "v")], "t"));
            out.push(el("div", &[(&w, " y=")], "t"));
            out.push(el("input", &[(&w, "v")], ""));
        }
        out
    }

    /// The totality search's inputs: `count` strings of 0 to 24 bytes from a fixed LCG over the
    /// grammar's risky bytes and one 2-byte UTF-8 character, then the edge list.
    pub fn totality_inputs(count: usize) -> Vec<String> {
        let parts = ["<", ">", "/", "!", "-", "=", "\"", "&", ";", " ", "a", "t", "s", "y", "l", "e", "é"];
        let mut r = Lcg(0x5eed);
        let mut out: Vec<String> = (0..count)
            .map(|_| {
                let len = r.below(25);
                let mut s = String::new();
                while s.len() < len {
                    s.push_str(parts[r.below(parts.len())]);
                }
                s
            })
            .collect();
        for e in ["", "<", "</", "<!--", "<!-", "<a", "<a b=\"", "<style>", "<style></sty", "&", "&amp", "<a b", "<a b=", "<a =\"x\">", "</a></b>x", "<svg><style>", "<script></script"] {
            out.push(e.to_string());
        }
        out.push("<b>".repeat(10_000));
        out
    }
}

#[cfg(test)]
mod tests {
    use super::testing::*;
    use super::*;

    #[test]
    fn cases_build_as_printed() {
        for c in CASES {
            let mut t = Tree::default();
            let tops = build(&mut t, c.html, c.ns);
            assert_eq!(dump(&tops, &|n| t.view(n)), c.tree, "case {}", c.name);
            for (path, want) in c.refs {
                let n = resolve(&tops, path, |n| t.kids(n)).unwrap_or_else(|| panic!("case {}: ref {path:?} names no node", c.name));
                assert_eq!(named(&|n| t.view(n), n), *want, "case {}: ref {path:?}", c.name);
            }
        }
    }

    #[test]
    fn xs1d_vectors() {
        for (ns, html, want) in XS1D_VECTORS {
            assert_eq!(tree_dump(html, *ns), *want, "{html:?}");
        }
    }

    #[test]
    fn payloads_build_pinned_trees() {
        for (html, want) in PAYLOADS {
            assert_eq!(tree_dump(html, Ns::Html), *want, "{html:?}");
        }
    }

    /// The probe found 430 of these 18,720 inputs panicking in opdom's old reader.
    #[test]
    fn names_search_never_panics() {
        let all = names_search();
        assert_eq!(all.len(), 18_720);
        let mut built = 0;
        for html in &all {
            let mut t = Tree::default();
            build(&mut t, html, Ns::Html);
            built += 1;
        }
        assert_eq!(built, 18_720);
    }

    #[test]
    fn totality() {
        let inputs = totality_inputs(200_000);
        for html in &inputs {
            for ns in [Ns::Html, Ns::Svg] {
                let mut t = Tree::default();
                build(&mut t, html, ns);
            }
        }
        // The deep nesting is built with no recursion.
        let mut t = Tree::default();
        let tops = build(&mut t, &"<b>".repeat(10_000), Ns::Html);
        let mut path = vec![0u32; 10_000];
        assert!(resolve(&tops, &path, |n| t.kids(n)).is_some());
        path.push(0);
        assert!(resolve(&tops, &path, |n| t.kids(n)).is_none());
    }

    #[test]
    fn edges() {
        assert_eq!(tree_dump("", Ns::Html), "");
        assert_eq!(tree_dump("<", Ns::Html), "<></>");
        assert_eq!(tree_dump("</", Ns::Html), "");
        assert_eq!(tree_dump("x</a>y", Ns::Html), r#""x""y""#);
        assert_eq!(tree_dump("<!--", Ns::Html), "<!---->");
        assert_eq!(tree_dump("<!-- a", Ns::Html), "<!-- a-->");
        assert_eq!(tree_dump("<!-", Ns::Html), "<!-></>");
        assert_eq!(tree_dump("<a", Ns::Html), "<a></>");
        assert_eq!(tree_dump("<a b=\"", Ns::Html), r#"<a b=""></>"#);
        assert_eq!(tree_dump("<a b=\"c", Ns::Html), r#"<a b="c"></>"#);
        assert_eq!(tree_dump("<a =\"x\">y", Ns::Html), r#"<a>"y"</>"#);
        assert_eq!(tree_dump("<style>", Ns::Html), "<style></>");
        assert_eq!(tree_dump("<style>a</sty", Ns::Html), r#"<style>"a</sty"</>"#);
        assert_eq!(tree_dump("<style>a</style", Ns::Html), r#"<style>"a"</>"#);
        assert_eq!(tree_dump("<style>a</style>b", Ns::Html), r#"<style>"a"</>"b""#);
        assert_eq!(tree_dump("&", Ns::Html), r#""&""#);
        assert_eq!(tree_dump("&amp", Ns::Html), r#""&amp""#);
        assert_eq!(tree_dump("<b>é</b>", Ns::Html), r#"<b>"é"</>"#);
    }

    /// The reader against the printer: random view trees printed by a port of the engine's
    /// printer read back as the printed tree, node for node. The render law cannot see a
    /// reader bug that keeps the node count (both of its sides use this reader); this can.
    #[test]
    fn round_trip() {
        let mut r = Lcg(7);
        for k in 0..2_000 {
            let g: Vec<Gen> = (0..1 + r.below(3)).map(|_| random_view(&mut r, 4, false)).collect();
            let mut html = String::new();
            print(&g, Ns::Html, false, &mut html);
            let mut want = String::new();
            printed(&g, Ns::Html, &mut want);
            assert_eq!(tree_dump(&html, Ns::Html), want, "tree {k}: {html:?}");
        }
    }

    /// XS1 (d): the rows of hostlib/test/markup.txt, each element's static render in its place:
    /// the printer's port prints it, and the reader makes the element with no children (void),
    /// its text as it is (raw text), none (a raw text that would end it) or its text decoded.
    #[test]
    fn markup_table() {
        let decoded = |s: &str| {
            let b = s.as_bytes();
            let mut out = Vec::new();
            let mut i = 0;
            while i < b.len() {
                if b[i] == b'%' {
                    out.push(u8::from_str_radix(&s[i + 1..i + 3], 16).unwrap());
                    i += 3;
                } else {
                    out.push(b[i]);
                    i += 1;
                }
            }
            String::from_utf8(out).unwrap()
        };
        let mut n = 0;
        for line in include_str!("../../../../hostlib/test/markup.txt").lines().filter(|l| !l.starts_with('#') && !l.is_empty()) {
            let f: Vec<String> = line.split(' ').map(decoded).collect();
            let (place, tag, text, page) = (f[0].as_str(), f[1].as_str(), f[2].as_str(), f[3].as_str());
            let wrap: &[&str] = match place {
                "html" => &["div"],
                "svg" => &["svg"],
                "math" => &["math"],
                "fo" => &["svg", "foreignObject"],
                "mtext" => &["math", "mtext"],
                _ => panic!("{line}: no such place"),
            };
            let ns = wrap.iter().fold(Ns::Html, |ns, t| Ns::of(t, ns).child_of(t));
            let ens = Ns::of(tag, ns);
            let low = text.to_ascii_lowercase();
            let ends = is_raw(ens, tag) && (low.contains(&format!("</{}", tag.to_ascii_lowercase())) || (tag.eq_ignore_ascii_case("script") && low.contains("<!--")));
            let kids = if is_void(ens, tag) || ends { vec![] } else { vec![Gen::Text(text.to_string())] };
            let g = wrap.iter().rev().fold(Gen::El(tag.to_string(), vec![], kids), |inner, t| Gen::El(t.to_string(), vec![], vec![inner]));
            let mut html = String::new();
            print(std::slice::from_ref(&g), Ns::Html, false, &mut html);
            let around = wrap.iter().rev().fold(page.to_string(), |inner, t| format!("<{t}>{inner}</{t}>"));
            assert_eq!(html, around, "{line}: the printer");
            let mut want = String::new();
            printed(std::slice::from_ref(&g), Ns::Html, &mut want);
            assert_eq!(tree_dump(&around, Ns::Html), want, "{line}: the reader");
            n += 1;
        }
        assert!(n >= 30);
    }

    #[test]
    fn resolve_hits_and_misses() {
        let mut t = Tree::default();
        let tops = build(&mut t, "<a><b></b><c>x</c></a><d></d>", Ns::Html);
        let name = |n: usize| named(&|n| t.view(n), n);
        assert_eq!(resolve(&tops, &[0], |n| t.kids(n)).map(name).as_deref(), Some("a"));
        assert_eq!(resolve(&tops, &[0, 1, 0], |n| t.kids(n)).map(name).as_deref(), Some("\"x\""));
        assert_eq!(resolve(&tops, &[1], |n| t.kids(n)).map(name).as_deref(), Some("d"));
        assert_eq!(resolve(&tops, &[2], |n| t.kids(n)), None, "a miss at the top");
        assert_eq!(resolve(&tops, &[0, 1, 1], |n| t.kids(n)), None, "a miss deep");
        assert_eq!(resolve(&tops, &[0, 1, 0, 0], |n| t.kids(n)), None, "a step into a text");
        assert_eq!(resolve(&tops, &[], |n| t.kids(n)), None, "an empty path");
    }

    #[test]
    fn ref_miss_message() {
        let m = ref_miss("blitz applier", 7, 3, &[0, 2, 1], "<p>\"x\"</p>", 2);
        assert_eq!(m, "blitz applier: template 7: ref 3 (path [0, 2, 1]) names no node: the template's HTML makes 2 top nodes; HTML: <p>\\\"x\\\"</p>");
        let long = "é".repeat(150);
        assert!(ref_miss("opdom", 1, 0, &[0], &long, 0).ends_with(" ..."));
    }

    #[test]
    fn names() {
        assert_eq!(attr_name(Ns::Html, "tabIndex"), AttrName { xlink: false, local: "tabindex".into() });
        assert_eq!(attr_name(Ns::Svg, "viewBox"), AttrName { xlink: false, local: "viewBox".into() });
        assert_eq!(attr_name(Ns::Html, "xlink:href"), AttrName { xlink: true, local: "href".into() });
        assert_eq!(attr_name(Ns::Svg, "xlink:href").qualified(), "xlink:href");
        assert_eq!(element_name(Ns::Html, "DIV"), "div");
        assert_eq!(element_name(Ns::Svg, "foreignObject"), "foreignObject");
        assert_eq!(Ns::Svg.child_of("foreignObject"), Ns::Html);
        assert_eq!(Ns::Svg.child_of("g"), Ns::Svg);
        assert_eq!(Ns::Math.child_of("mi"), Ns::Html);
        assert_eq!(Ns::Html.child_of("div"), Ns::Html);
        assert_eq!(Ns::of("svg", Ns::Html), Ns::Svg);
        assert_eq!(Ns::of("g", Ns::Svg), Ns::Svg);
    }
}
