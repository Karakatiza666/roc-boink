//! The animation specs on the Blitz host (docs/ANIMATION_DESIGN.md 8.5, docs/ANIMATION_ENGINES.md
//! 3.1): the spec parser and the `@keyframes` rules of a spec. `blitzview.rs` registers the
//! rules in a host `<style>` element and plays them with an inline `animation`.
//!
//! Spec grammar: `kind (name=value)* [always] [global]`, one space between tokens. Every value
//! is percent-encoded (D4b, 8.5.7: `%XX`, either case, is the byte XX); `value` decodes it.
//! The host reads no kind name (step E4, as `runtime.js` `spec()`: the built-ins `fade` ...
//! `flip` are Roc in `html.Anim`, on the generic kind `keyframes`):
//!
//! - A spec with `frames=F` (`keyframes`: every `html.Anim` constructor and built-in;
//!   `custom`: `Anim.custom`, 26 sampled frames) is a `Spec`: `F` is the intro's `@keyframes`
//!   body; the outro has each `P%` at `(100 - P)%`. A frame value `var(--boink-m-PROP)` is the
//!   element's computed PROP before the play (`Spec::measures`; the host sets the custom
//!   property). On `data-boink-animate` the intro rule is a FLIP play with `--boink-dx`,
//!   `--boink-dy`, `--boink-sx` and `--boink-sy` set by the host (`Spec::flip_animation`).
//! - A spec with no `frames=` is the `css` phases of 8.3.4 on t, in and out, and no FLIP on
//!   `data-boink-animate`. When its kind is not `css` (an old `fade duration=200`, from an
//!   app or a dev-specs file built before E5), `not_played` names it and the host reports it.
//!
//! A field that is missing or not a number gets its default (400 ms, 0 ms, `linear`), so a
//! bad spec never makes bad CSS.

/// The side of a play: the intro (from the closed state) or the outro (to it).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Side {
    In,
    Out,
}

/// A parsed spec with frames (`keyframes`, `custom`).
#[derive(Clone, Debug, PartialEq)]
pub struct Spec {
    /// ms.
    pub duration: f64,
    /// ms.
    pub delay: f64,
    /// A CSS easing (no spaces).
    pub easing: String,
    /// Plays also under reduced motion (`Anim.always`).
    pub always: bool,
    /// The decoded `frames=` value: the intro's `@keyframes` body.
    frames: String,
    /// The properties measured before a play: (longhand, the custom property that holds its
    /// computed value), one for each `var(--boink-m-PROP)` of the frames.
    measures: Vec<(String, String)>,
}

/// The kind of spec `text` when it has no frames and is not `css`: a spec the host does not
/// play (an old per-kind spec such as `fade duration=200`, or a `keyframes` spec that lost its
/// `frames=`). None for a spec with frames, for `css` and for an empty text.
pub fn not_played(text: &str) -> Option<&str> {
    let mut toks = text.split(' ').filter(|t| !t.is_empty());
    let kind = toks.next()?;
    (kind != "css" && !toks.any(|t| t.starts_with("frames="))).then_some(kind)
}

/// The value of a `name=value` token: `%XX` (either case) is the byte XX; the raw text when
/// the result is not UTF-8 (`runtime.js`: `decodeURIComponent`, else the raw text).
fn value(raw: &str) -> String {
    if !raw.contains('%') {
        return raw.to_string();
    }
    let b = raw.as_bytes();
    let mut out = Vec::with_capacity(b.len());
    let mut i = 0;
    while i < b.len() {
        let hex = |c: u8| (c as char).to_digit(16);
        if b[i] == b'%' && i + 2 < b.len() {
            if let (Some(h), Some(l)) = (hex(b[i + 1]), hex(b[i + 2])) {
                out.push((h * 16 + l) as u8);
                i += 3;
                continue;
            }
        }
        out.push(b[i]);
        i += 1;
    }
    String::from_utf8(out).unwrap_or_else(|_| raw.to_string())
}

/// The keyframes of a `frames=` body (`P%{style}...`, decoded): (P, style). A style with a
/// brace, or a body that is not in this form, gives none, so the body cannot end its rule.
fn frames(body: &str) -> Vec<(f64, String)> {
    let mut out = Vec::new();
    let mut rest = body.trim();
    while !rest.is_empty() {
        let Some((sel, after)) = rest.split_once('{') else { return Vec::new() };
        let Some((style, next)) = after.split_once('}') else { return Vec::new() };
        let Some(p) = sel.trim().strip_suffix('%').and_then(|p| p.trim().parse::<f64>().ok()).filter(|p| (0.0..=100.0).contains(p)) else { return Vec::new() };
        if style.contains('{') {
            return Vec::new();
        }
        out.push((p, style.trim().to_string()));
        rest = next.trim_start();
    }
    out
}

/// The names PROP of each `var(--boink-m-PROP)` in `text`, once each, in text order.
fn measured(text: &str) -> Vec<String> {
    let mut out: Vec<String> = Vec::new();
    for (at, _) in text.match_indices("var(--boink-m-") {
        let rest = &text[at + "var(--boink-m-".len()..];
        let end = rest.find(|c: char| !(c.is_ascii_alphanumeric() || c == '-' || c == '_')).unwrap_or(rest.len());
        let name = &rest[..end];
        if !name.is_empty() && rest[end..].starts_with(')') && !out.iter().any(|n| n == name) {
            out.push(name.to_string());
        }
    }
    out
}

/// A number written as CSS writes it (`20`, `0.5`, `-12.5`).
fn num_css(x: f64) -> String {
    format!("{x}")
}

impl Spec {
    /// The spec of `text`; None when it has no `frames=` (whatever its kind).
    pub fn parse(text: &str) -> Option<Spec> {
        let toks = text.split(' ').filter(|t| !t.is_empty()).skip(1);
        if !toks.clone().any(|t| t.starts_with("frames=")) {
            return None;
        }
        let mut s = Spec { duration: 400.0, delay: 0.0, easing: "linear".into(), always: false, frames: String::new(), measures: Vec::new() };
        for t in toks {
            match t.split_once('=') {
                Some(("duration", v)) => s.duration = v.parse::<f64>().ok().filter(|d| d.is_finite() && *d >= 0.0).unwrap_or(400.0),
                Some(("delay", v)) => s.delay = v.parse::<f64>().ok().filter(|d| d.is_finite()).unwrap_or(0.0),
                Some(("easing", v)) if !v.is_empty() => s.easing = value(v),
                Some(("frames", v)) => s.frames = value(v),
                None if t == "always" => s.always = true,
                _ => {}
            }
        }
        s.measures = measured(&s.frames).into_iter().map(|p| (p.clone(), format!("--boink-m-{p}"))).collect();
        Some(s)
    }

    /// The properties to measure before a play: (longhand, custom property). The host sets
    /// each custom property inline to the computed longhand, after the element's old motion
    /// stopped and a style pass.
    pub fn measures(&self) -> &[(String, String)] {
        &self.measures
    }

    /// The name of the rule of side `side` for the spec registered as number `n`.
    pub fn rule_name(n: usize, side: Side) -> String {
        format!("boink-k{n}-{}", if side == Side::In { "in" } else { "out" })
    }

    /// The two `@keyframes` rules of this spec, registered as number `n`: the intro plays the
    /// frames as they are; the outro has each P% at (100 - P)%, so its easing still runs
    /// forward in time (not `animation-direction: reverse`). A missing 0% or 100% keyframe is
    /// the element's own style (the implicit keyframe).
    pub fn rules(&self, n: usize) -> String {
        let fs = frames(&self.frames);
        let body = |out: bool| fs.iter().map(|(p, st)| format!(" {}% {{ {st} }}", num_css(if out { 100.0 - p } else { *p }))).collect::<String>();
        format!("@keyframes {} {{{} }}\n@keyframes {} {{{} }}\n", Spec::rule_name(n, Side::In), body(false), Spec::rule_name(n, Side::Out), body(true))
    }

    /// The inline `animation` of a play of rule `name` with `delay` ms.
    pub fn animation(&self, name: &str, delay: f64) -> String {
        format!("{name} {}ms {} {}ms 1 both", num_css(self.duration), self.easing, num_css(delay))
    }

    /// The inline `animation` of a `keyframes` FLIP of rule `name` (docs/ANIMATION_ENGINES.md
    /// 12.3): one play with the spec's delay, `backwards` (the first frame holds during the
    /// delay; no fill after the end).
    pub fn flip_animation(&self, name: &str) -> String {
        format!("{name} {}ms {} {}ms 1 backwards", num_css(self.duration), self.easing, num_css(self.delay))
    }
}

/// The specs in a template's HTML: the values of its ` data-boink-t|in|out|animate="..."`
/// attributes (`runtime.js` does the same scan at TEMPLATE), with the entities the
/// engine writes in attribute values decoded (a `data-boink-animate` spec registers as a
/// t, in or out spec does, E2).
pub fn specs_in(html: &str) -> Vec<String> {
    let mut out = Vec::new();
    let mut rest = html;
    while let Some(at) = rest.find(" data-boink-") {
        rest = &rest[at + " data-boink-".len()..];
        let Some(after) = ["t=\"", "in=\"", "out=\"", "animate=\""].iter().find_map(|p| rest.strip_prefix(p)) else { continue };
        let Some(end) = after.find('"') else { break };
        out.push(unescape(&after[..end]));
        rest = &after[end..];
    }
    out
}

fn unescape(s: &str) -> String {
    if !s.contains('&') {
        return s.to_string();
    }
    s.replace("&quot;", "\"").replace("&#39;", "'").replace("&lt;", "<").replace("&gt;", ">").replace("&amp;", "&")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parse_fields_and_flags() {
        let s = Spec::parse("keyframes duration=200 delay=50 easing=cubic-bezier(0.33,1,0.68,1) frames=0%25{opacity:0} always global").unwrap();
        assert_eq!((s.duration, s.delay, s.easing.as_str(), s.always), (200.0, 50.0, "cubic-bezier(0.33,1,0.68,1)", true));
        assert_eq!(s.animation("boink-k3-in", -100.0), "boink-k3-in 200ms cubic-bezier(0.33,1,0.68,1) -100ms 1 both");
        assert_eq!(Spec::parse("css global"), None);
        assert_eq!(Spec::parse("text"), None);
        assert_eq!(Spec::parse(""), None);
        // A bad number gets the default; no easing is `linear`.
        let d = Spec::parse("custom duration=x delay=y easing= frames=0%25{opacity:0}").unwrap();
        assert_eq!(Spec::parse("keyframes duration=200"), None, "no frames");
        assert_eq!((d.duration, d.delay, d.easing.as_str(), d.always), (400.0, 0.0, "linear", false));
    }

    /// E4: the host reads no kind name. The old per-kind specs (no frames) are not played and
    /// are reported; a spec with frames plays whatever its kind.
    #[test]
    fn frames_decide_not_kinds() {
        for k in ["fade", "fly", "slide", "scale", "blur", "flip"] {
            let text = format!("{k} duration=200 delay=0 easing=linear");
            assert_eq!(Spec::parse(&text), None, "{k}");
            assert_eq!(not_played(&text), Some(k));
        }
        assert_eq!(not_played("keyframes duration=1"), Some("keyframes"));
        assert_eq!(not_played("css global"), None);
        assert_eq!(not_played("custom frames=0%25{opacity:0}"), None);
        assert_eq!(not_played("spin duration=1 frames=0%25{opacity:0}"), None);
        assert_eq!(not_played(""), None);
        assert!(Spec::parse("spin duration=100 frames=0%25{opacity:0}").is_some_and(|s| s.duration == 100.0));
    }

    #[test]
    fn values_are_decoded() {
        let s = Spec::parse("keyframes duration=200 delay=0 easing=linear(0,0.25%2050%25,1) frames=").unwrap();
        assert_eq!(s.easing, "linear(0,0.25 50%,1)");
        assert_eq!(value("a%3db%3D%zz%4"), "a=b=%zz%4");
        assert_eq!(value("%ff"), "%ff", "not UTF-8: the raw text");
    }

    #[test]
    fn custom_frames_both_sides() {
        let s = Spec::parse("custom duration=200 delay=0 easing=linear frames=0%25{opacity:%200}40%25{opacity:%200.4;%20margin-left:%203.2px}100%25{opacity:%201} always global").unwrap();
        assert!(s.always);
        assert_eq!(
            s.rules(2),
            "@keyframes boink-k2-in { 0% { opacity: 0 } 40% { opacity: 0.4; margin-left: 3.2px } 100% { opacity: 1 } }\n@keyframes boink-k2-out { 100% { opacity: 0 } 60% { opacity: 0.4; margin-left: 3.2px } 0% { opacity: 1 } }\n"
        );
        let bad = Spec::parse("custom frames=0%25{a:b}}x{").unwrap();
        assert_eq!(bad.rules(0), "@keyframes boink-k0-in { }\n@keyframes boink-k0-out { }\n");
        let empty = Spec::parse("keyframes duration=200 frames=").unwrap();
        assert_eq!(empty.rules(1), "@keyframes boink-k1-in { }\n@keyframes boink-k1-out { }\n");
    }

    #[test]
    fn specs_of_a_template() {
        let html = "<div data-boink-t=\"keyframes duration=200\"></div><p data-boink-in=\"css\" data-boink-out=\"custom x=&quot;1\"></p><i data-boink-tx=\"no\"></i><b data-boink-animate=\"keyframes duration=9\"></b>";
        assert_eq!(specs_in(html), vec!["keyframes duration=200", "css", "custom x=\"1", "keyframes duration=9"]);
    }

    /// E2 (docs/ANIMATION_ENGINES.md 12.3): `keyframes` has the rules of `custom`; the names of
    /// its `var(--boink-m-PROP)` values are measured; its FLIP play has no fill after the end.
    #[test]
    fn keyframes_kind() {
        let s = Spec::parse("keyframes duration=200 delay=0 easing=linear frames=0%25{height:0px;overflow:hidden}100%25{height:var(--boink-m-height);margin-top:var(--boink-m-margin-top);padding:var(--boink-m-height)} always global").unwrap();
        assert!(s.always);
        let m: Vec<(&str, &str)> = s.measures().iter().map(|(a, b)| (a.as_str(), b.as_str())).collect();
        assert_eq!(m, vec![("height", "--boink-m-height"), ("margin-top", "--boink-m-margin-top")]);
        assert_eq!(
            s.rules(1),
            "@keyframes boink-k1-in { 0% { height:0px;overflow:hidden } 100% { height:var(--boink-m-height);margin-top:var(--boink-m-margin-top);padding:var(--boink-m-height) } }\n@keyframes boink-k1-out { 100% { height:0px;overflow:hidden } 0% { height:var(--boink-m-height);margin-top:var(--boink-m-margin-top);padding:var(--boink-m-height) } }\n"
        );
        let f = Spec::parse("keyframes duration=200 delay=5 easing=linear frames=0%25{transform:translate(var(--boink-dx),var(--boink-dy))%20scale(var(--boink-sx),var(--boink-sy))}").unwrap();
        assert!(f.measures().is_empty(), "the FLIP variables are not measured");
        assert_eq!(f.flip_animation("boink-k2-in"), "boink-k2-in 200ms linear 5ms 1 backwards");
        assert_eq!(Spec::parse("keyframes frames=").unwrap().easing, "linear");
        assert!(Spec::parse("keyframes frames=0%25{opacity:0}").unwrap().measures().is_empty());
    }
}
