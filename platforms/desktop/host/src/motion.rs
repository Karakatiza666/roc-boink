//! The built-in animation kinds on the desktop (docs/ANIMATION_DESIGN.md 8.5, step D4 = A7):
//! the spec parser and the `@keyframes` rules of a spec. `blitzview.rs` registers the rules
//! in a host `<style>` element and plays them with an inline `animation`.
//!
//! Spec grammar (8.5.2): `kind (name=value)* [always] [global]`, one space between tokens.
//! The kinds are `fade`, `fly`, `slide`, `scale`, `blur`; any other kind is not a built-in
//! (the `css` phases of 8.3.4). Every field is present; a field that is missing or not a
//! number gets Svelte's default, so a bad spec never makes bad CSS. Every value is
//! percent-encoded (D4b, 8.5.7: `%XX`, either case, is the byte XX); `value` decodes it.
//! `custom` (`Anim.custom`) carries its intro's `@keyframes` body in `frames=`.
//!
//! Step E2 (docs/ANIMATION_ENGINES.md 3.1, 12.3): the generic kind `keyframes` has the grammar
//! and the rules of `custom`. A frame value `var(--boink-m-PROP)` is the element's computed PROP
//! before the play (`Spec::measures`; the host sets the custom property). On
//! `data-boink-animate` its intro rule is a FLIP play with `--boink-dx`, `--boink-dy`,
//! `--boink-sx` and `--boink-sy` set by the host (`Spec::flip_animation`).

/// A built-in kind.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    Fade,
    Fly,
    Slide,
    Scale,
    Blur,
    /// `Anim.custom`: the keyframes come with the spec (`frames=`).
    Custom,
    /// The generic kind (docs/ANIMATION_ENGINES.md 3.1): as `Custom`; also a FLIP on
    /// `data-boink-animate`.
    Keyframes,
}

/// The side of a play: the intro (from the closed state) or the outro (to it).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Side {
    In,
    Out,
}

/// A parsed spec of a built-in kind.
#[derive(Clone, Debug, PartialEq)]
pub struct Spec {
    pub kind: Kind,
    /// ms.
    pub duration: f64,
    /// ms.
    pub delay: f64,
    /// A CSS easing (no spaces).
    pub easing: String,
    /// Plays also under reduced motion (`Anim.always`).
    pub always: bool,
    /// The kind's own fields (name, value), in spec order.
    fields: Vec<(String, String)>,
    /// The properties measured before a play: (longhand, the custom property that holds its
    /// computed value). `slide`: its 7 longhands; frames: each `var(--boink-m-PROP)`.
    measures: Vec<(String, String)>,
}

/// The longhands that `slide` animates on its axis, and the custom property that holds
/// the measured open value of each (8.5.5).
pub const SLIDE_Y: [&str; 7] = ["height", "padding-top", "padding-bottom", "margin-top", "margin-bottom", "border-top-width", "border-bottom-width"];
pub const SLIDE_X: [&str; 7] = ["width", "padding-left", "padding-right", "margin-left", "margin-right", "border-left-width", "border-right-width"];
pub const SLIDE_VARS: [&str; 7] = ["--boink-size", "--boink-p1", "--boink-p2", "--boink-m1", "--boink-m2", "--boink-b1", "--boink-b2"];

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

/// The keyframes of a `custom` body (`P%{style}...`, decoded): (P, style). A style with a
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
    /// The spec of `text`; None when its kind is not a built-in.
    pub fn parse(text: &str) -> Option<Spec> {
        let mut toks = text.split(' ').filter(|t| !t.is_empty());
        let kind = match toks.next()? {
            "fade" => Kind::Fade,
            "fly" => Kind::Fly,
            "slide" => Kind::Slide,
            "scale" => Kind::Scale,
            "blur" => Kind::Blur,
            "custom" => Kind::Custom,
            "keyframes" => Kind::Keyframes,
            _ => return None,
        };
        let mut s = Spec { kind, duration: 400.0, delay: 0.0, easing: String::new(), always: false, fields: Vec::new(), measures: Vec::new() };
        for t in toks {
            match t.split_once('=') {
                Some(("duration", v)) => s.duration = v.parse::<f64>().ok().filter(|d| d.is_finite() && *d >= 0.0).unwrap_or(400.0),
                Some(("delay", v)) => s.delay = v.parse::<f64>().ok().filter(|d| d.is_finite()).unwrap_or(0.0),
                Some(("easing", v)) => s.easing = value(v),
                Some((name, v)) => s.fields.push((name.to_string(), value(v))),
                None if t == "always" => s.always = true,
                None => {}
            }
        }
        if s.easing.is_empty() {
            s.easing = match kind {
                Kind::Fade | Kind::Custom | Kind::Keyframes => "linear",
                Kind::Blur => "cubic-bezier(0.65,0,0.35,1)",
                _ => "cubic-bezier(0.33,1,0.68,1)",
            }
            .to_string();
        }
        s.measures = match s.slide_props() {
            Some(ps) => ps.iter().zip(SLIDE_VARS).map(|(p, v)| (p.to_string(), v.to_string())).collect(),
            None => measured(s.frames_text()).into_iter().map(|p| (p.clone(), format!("--boink-m-{p}"))).collect(),
        };
        Some(s)
    }

    /// The decoded `frames=` value (empty when there is none).
    fn frames_text(&self) -> &str {
        self.fields.iter().find(|(k, _)| k == "frames").map_or("", |(_, v)| v.as_str())
    }

    /// The properties to measure before a play: (longhand, custom property). The host sets
    /// each custom property inline to the computed longhand, after the element's old motion
    /// stopped and a style pass.
    pub fn measures(&self) -> &[(String, String)] {
        &self.measures
    }

    /// Field `name` as a number (`default` when it is missing or not a finite number).
    fn num(&self, name: &str, default: f64) -> f64 {
        self.fields.iter().find(|(n, _)| n == name).and_then(|(_, v)| v.parse::<f64>().ok()).filter(|x| x.is_finite()).unwrap_or(default)
    }

    /// `slide` on the x axis.
    pub fn axis_x(&self) -> bool {
        self.fields.iter().any(|(n, v)| n == "axis" && v.eq_ignore_ascii_case("x"))
    }

    /// The longhands `slide` measures (None for another kind).
    pub fn slide_props(&self) -> Option<&'static [&'static str; 7]> {
        (self.kind == Kind::Slide).then(|| if self.axis_x() { &SLIDE_X } else { &SLIDE_Y })
    }

    /// The closed state of 8.5.2 as CSS declarations.
    fn closed(&self) -> String {
        let o = num_css(self.num("opacity", 0.0));
        match self.kind {
            Kind::Fade => "opacity: 0".to_string(),
            Kind::Fly => format!("transform: translate({}px, {}px); opacity: {o}", num_css(self.num("x", 0.0)), num_css(self.num("y", 0.0))),
            Kind::Scale => format!("transform: scale({}); opacity: {o}", num_css(self.num("start", 0.0))),
            Kind::Blur => format!("filter: blur({}px); opacity: {o}", num_css(self.num("amount", 5.0))),
            Kind::Slide => {
                let mut d: Vec<String> = self.slide_props().unwrap().iter().map(|p| format!("{p}: 0px")).collect();
                d.push("overflow: hidden".into());
                d.join("; ")
            }
            Kind::Custom | Kind::Keyframes => String::new(),
        }
    }

    /// The open state when a keyframe must name it (`slide`: the measured values, which
    /// the host sets as custom properties on the element when it plays); None: the
    /// element's own style (the keyframe is left out).
    fn open(&self) -> Option<String> {
        let props = self.slide_props()?;
        let mut d: Vec<String> = props.iter().zip(SLIDE_VARS).map(|(p, v)| format!("{p}: var({v})")).collect();
        d.push("overflow: hidden".into());
        Some(d.join("; "))
    }

    /// The name of the rule of side `side` for the spec registered as number `n`.
    pub fn rule_name(n: usize, side: Side) -> String {
        format!("boink-k{n}-{}", if side == Side::In { "in" } else { "out" })
    }

    /// The two `@keyframes` rules of this spec, registered as number `n`: the intro from
    /// the closed state, the outro to it. The other end is the open state.
    pub fn rules(&self, n: usize) -> String {
        if matches!(self.kind, Kind::Custom | Kind::Keyframes) {
            // The intro plays the frames as they are; the outro has each P% at (100 - P)%, so
            // its easing still runs forward in time (not `animation-direction: reverse`).
            let fs = frames(self.frames_text());
            let body = |out: bool| fs.iter().map(|(p, st)| format!(" {}% {{ {st} }}", num_css(if out { 100.0 - p } else { *p }))).collect::<String>();
            return format!("@keyframes {} {{{} }}\n@keyframes {} {{{} }}\n", Spec::rule_name(n, Side::In), body(false), Spec::rule_name(n, Side::Out), body(true));
        }
        let closed = self.closed();
        let (open_from, open_to) = match self.open() {
            Some(o) => (format!(" from {{ {o}; }}"), format!(" to {{ {o}; }}")),
            None => (String::new(), String::new()),
        };
        format!(
            "@keyframes {} {{ from {{ {closed}; }}{open_to} }}\n@keyframes {} {{{open_from} to {{ {closed}; }} }}\n",
            Spec::rule_name(n, Side::In),
            Spec::rule_name(n, Side::Out)
        )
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

/// The spec of a `data-boink-animate` attribute (docs/ANIMATION_DESIGN.md 8.6.2): any kind
/// plays as `flip`, and only these fields count. Defaults as `Anim.flip({})`.
#[derive(Clone, Debug, PartialEq)]
pub struct FlipSpec {
    /// ms.
    pub duration: f64,
    /// ms.
    pub delay: f64,
    /// A CSS easing.
    pub easing: String,
    /// Plays also under reduced motion (`Anim.always`).
    pub always: bool,
}

impl FlipSpec {
    pub fn parse(text: &str) -> FlipSpec {
        let mut s = FlipSpec { duration: 400.0, delay: 0.0, easing: "cubic-bezier(0.33,1,0.68,1)".into(), always: false };
        for t in text.split(' ').skip(1).filter(|t| !t.is_empty()) {
            match t.split_once('=') {
                Some(("duration", v)) => s.duration = value(v).parse::<f64>().ok().filter(|d| d.is_finite() && *d >= 0.0).unwrap_or(400.0),
                Some(("delay", v)) => s.delay = value(v).parse::<f64>().ok().filter(|d| d.is_finite()).unwrap_or(0.0),
                Some(("easing", v)) if !v.is_empty() => s.easing = value(v),
                None if t == "always" => s.always = true,
                _ => {}
            }
        }
        s
    }

    /// The inline `transition` of a play.
    pub fn transition(&self) -> String {
        format!("transform {}ms {} {}ms", num_css(self.duration), self.easing, num_css(self.delay))
    }
}

/// The specs in a template's HTML: the values of its ` data-boink-t|in|out|animate="..."`
/// attributes (`runtime.js` does the same scan at TEMPLATE), with the entities the
/// engine writes in attribute values decoded. A `flip` spec on `data-boink-animate` is not
/// a built-in kind, so it is not registered; a `keyframes` spec there is (E2).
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
    fn flip_spec() {
        let s = FlipSpec::parse("flip duration=200 delay=0 easing=linear always");
        assert_eq!((s.duration, s.delay, s.easing.as_str(), s.always), (200.0, 0.0, "linear", true));
        assert_eq!(s.transition(), "transform 200ms linear 0ms");
        let d = FlipSpec::parse("flip duration=400 delay=0 easing=cubic-bezier%280.33%2C1%2C0.68%2C1%29");
        assert_eq!((d.duration, d.easing.as_str(), d.always), (400.0, "cubic-bezier(0.33,1,0.68,1)", false));
        // Any kind plays as flip; a bad number gets the default.
        let k = FlipSpec::parse("crossfade duration=x delay=50");
        assert_eq!((k.duration, k.delay, k.easing.as_str()), (400.0, 50.0, "cubic-bezier(0.33,1,0.68,1)"));
    }

    #[test]
    fn parse_kinds_and_flags() {
        let s = Spec::parse("fly duration=200 delay=0 easing=linear x=0 y=20 opacity=0 always global").unwrap();
        assert_eq!((s.kind, s.duration, s.delay, s.easing.as_str(), s.always), (Kind::Fly, 200.0, 0.0, "linear", true));
        assert_eq!(s.closed(), "transform: translate(0px, 20px); opacity: 0");
        assert_eq!(Spec::parse("css global"), None);
        assert_eq!(Spec::parse("text"), None);
        let b = Spec::parse("blur duration=400 delay=0 easing=cubic-bezier(0.65,0,0.35,1) amount=5 opacity=0.5").unwrap();
        assert_eq!(b.closed(), "filter: blur(5px); opacity: 0.5");
        assert!(!b.always);
    }

    #[test]
    fn rules_of_each_side() {
        let f = Spec::parse("fade duration=200 delay=0 easing=linear").unwrap();
        assert_eq!(f.rules(3), "@keyframes boink-k3-in { from { opacity: 0; } }\n@keyframes boink-k3-out { to { opacity: 0; } }\n");
        assert_eq!(f.animation("boink-k3-in", -100.0), "boink-k3-in 200ms linear -100ms 1 both");
        let s = Spec::parse("slide duration=400 delay=0 easing=linear axis=x").unwrap();
        let r = s.rules(0);
        assert!(r.contains("from { width: 0px; padding-left: 0px;"), "{r}");
        assert!(r.contains("to { width: var(--boink-size); padding-left: var(--boink-p1);"), "{r}");
        assert!(r.contains("overflow: hidden; } }"), "{r}");
    }

    #[test]
    fn bad_numbers_get_defaults() {
        let s = Spec::parse("scale duration=x delay=0 easing=linear start=}a{ opacity=0").unwrap();
        assert_eq!(s.duration, 400.0);
        assert_eq!(s.closed(), "transform: scale(0); opacity: 0");
    }

    #[test]
    fn values_are_decoded() {
        let s = Spec::parse("fade duration=200 delay=0 easing=linear(0,0.25%2050%25,1)").unwrap();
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
    }

    #[test]
    fn specs_of_a_template() {
        let html = "<div data-boink-t=\"fade duration=200\"></div><p data-boink-in=\"css\" data-boink-out=\"fly x=&quot;1\"></p><i data-boink-tx=\"no\"></i><b data-boink-animate=\"keyframes duration=9\"></b>";
        assert_eq!(specs_in(html), vec!["fade duration=200", "css", "fly x=\"1", "keyframes duration=9"]);
    }

    /// E2 (docs/ANIMATION_ENGINES.md 12.3): `keyframes` has the rules of `custom`; the names of
    /// its `var(--boink-m-PROP)` values are measured; its FLIP play has no fill after the end.
    #[test]
    fn keyframes_kind() {
        let s = Spec::parse("keyframes duration=200 delay=0 easing=linear frames=0%25{height:0px;overflow:hidden}100%25{height:var(--boink-m-height);margin-top:var(--boink-m-margin-top);padding:var(--boink-m-height)} always global").unwrap();
        assert_eq!((s.kind, s.always), (Kind::Keyframes, true));
        let m: Vec<(&str, &str)> = s.measures().iter().map(|(a, b)| (a.as_str(), b.as_str())).collect();
        assert_eq!(m, vec![("height", "--boink-m-height"), ("margin-top", "--boink-m-margin-top")]);
        assert_eq!(
            s.rules(1),
            "@keyframes boink-k1-in { 0% { height:0px;overflow:hidden } 100% { height:var(--boink-m-height);margin-top:var(--boink-m-margin-top);padding:var(--boink-m-height) } }\n@keyframes boink-k1-out { 100% { height:0px;overflow:hidden } 0% { height:var(--boink-m-height);margin-top:var(--boink-m-margin-top);padding:var(--boink-m-height) } }\n"
        );
        let f = Spec::parse("keyframes duration=200 delay=5 easing=linear frames=0%25{transform:translate(var(--boink-dx),var(--boink-dy))%20scale(var(--boink-sx),var(--boink-sy))}").unwrap();
        assert!(f.measures().is_empty(), "the FLIP variables are not measured");
        assert_eq!(f.flip_animation("boink-k2-in"), "boink-k2-in 200ms linear 5ms 1 backwards");
        assert_eq!(Spec::parse("keyframes").unwrap().easing, "linear");
        let sl = Spec::parse("slide duration=400 delay=0 easing=linear").unwrap();
        assert_eq!(sl.measures()[0], ("height".to_string(), "--boink-size".to_string()));
        assert!(Spec::parse("fade").unwrap().measures().is_empty());
    }
}
