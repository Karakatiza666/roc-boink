//! What an `<input type=file>` shows (BOINK_CONSOLIDATE DF7): a button "Choose file" and, after
//! it, the name of the chosen file, the number of the chosen files, or "No file chosen", as in
//! browsers. Blitz gives the input no content (its cargo feature `file-input`, whose label
//! comes with a modal dialog on the main thread, is off), so both parts are generated content
//! of the host's user-agent sheet: no nodes, so selectors, event targets and the render law see
//! the input alone. The text after the button is the custom property `VAR`, an inline style
//! property with no `style` attribute, as a FLIP's (`blitzview.rs`).
//!
//! `BlitzView::set_files` sets the text when files are picked or dropped (`ui::picked`); a write
//! of the `style` attribute replaces the inline style, and the applier sets it again. `a11y.rs`
//! gives the input its role, name and description from the same texts.
//!
//! DF10: a text wider than the input ends in an ellipsis, as in browsers. Blitz paints no
//! `text-overflow: ellipsis`, so after each layout `BlitzView::resolve` asks `fit` for the text
//! that fits the input's width, measured with the font of the text as laid out, and shows that.
//! The accessible name, the description and the `value` keep the whole name.

use blitz_dom::{BaseDocument, DocumentMutator, NodeId};

/// The button's text, and the input's accessible name when it has none of its own.
pub const BUTTON: &str = "Choose file";
/// The text of an input with no chosen file.
pub const NONE: &str = "No file chosen";
/// The custom property with the text after the button (unset: `NONE`).
const VAR: &str = "--boink-files";

/// The user-agent rules. The size, text color and focus ring (Blitz's `input:focus`) are the
/// input's own, for the app to style; the parts' content and box are `!important`, so that an
/// app's reset (`*::before { padding: 0; border: 0 }`) keeps the button a button. A pointer goes
/// through them to the input: Blitz would give an event on them their own node as its target,
/// which is no file input.
pub const UA_CSS: &str = r#"
input[type="file"] { box-sizing: border-box; width: 20em; max-width: 100%; padding: 1px; border: none; border-radius: 3px; background-color: transparent; white-space: nowrap; overflow: clip; }
input[type="file"]::before { content: "Choose file" !important; display: inline-block; box-sizing: content-box; margin: 0 !important; margin-inline-end: 6px !important; padding: 1px 6px !important; border: 1px solid #767676 !important; border-radius: 3px; background-color: #efefef; color: black; pointer-events: none !important; }
input[type="file"]::after { content: var(--boink-files, "No file chosen") !important; pointer-events: none !important; }
input[type="file"]:disabled { color: #767676; }
input[type="file"]:disabled::before { border-color: #c4c4c4 !important; color: #767676; }
"#;

/// The files a file input holds: the text it shows after its button, and the first file's name.
/// `drawn` is `shown` as it is drawn: elided to the input's width (`fit`).
#[derive(Debug, PartialEq)]
pub struct Chosen {
    pub shown: String,
    pub first: String,
    pub drawn: String,
}

/// The files of the `change` lines `lines` (`store.rs`: `ID\tSIZE\tMIME\tNAME`): the text is
/// the name of one file or the number of several; None when there is none.
pub fn chosen(lines: &[String]) -> Option<Chosen> {
    let name = |l: &String| l.splitn(4, '\t').nth(3).map(str::to_string);
    let first = name(lines.first()?)?;
    let shown = if lines.len() == 1 { first.clone() } else { format!("{} files", lines.len()) };
    Some(Chosen { drawn: shown.clone(), shown, first })
}

/// The input's `value` (HTML 4.10.5.4, the "filename" mode): "C:\fakepath\" followed by the
/// name of the first file, or the empty string with none.
pub fn value(files: Option<&Chosen>) -> String {
    files.map_or(String::new(), |c| format!("C:\\fakepath\\{}", c.first))
}

/// `text` as a CSS string: any character a file name can have (a quote, a newline) is in it.
fn css_string(text: &str) -> String {
    let mut out = String::from("\"");
    for c in text.chars() {
        match c {
            '"' | '\\' => {
                out.push('\\');
                out.push(c);
            }
            c if c.is_control() => out.push_str(&format!("\\{:x} ", c as u32)),
            c => out.push(c),
        }
    }
    out.push('"');
    out
}

/// The input `n` shows `text` after its button (None: `NONE`).
pub fn show(m: &mut DocumentMutator, n: NodeId, text: Option<&str>) {
    match text {
        Some(t) => m.set_style_property(n, VAR, &css_string(t)),
        None => m.remove_style_property(n, VAR),
    }
}

/// The ellipsis a text that does not fit ends in.
const ELLIPSIS: char = '\u{2026}';

/// `full`, or its longest start followed by an ellipsis, so that it is at most `room` px wide,
/// with the advance of each character from `advance`. The sum of the advances is the width with
/// no kerning, which is at least the shaped width, so the text drawn fits.
fn elide(full: &str, room: f32, advance: impl Fn(char) -> f32) -> String {
    if full.chars().map(&advance).sum::<f32>() <= room {
        return full.to_string();
    }
    let room = room - advance(ELLIPSIS);
    let (mut width, mut end) = (0.0, 0);
    for (i, c) in full.char_indices() {
        width += advance(c);
        if width > room {
            break;
        }
        end = i + c.len_utf8();
    }
    format!("{}{ELLIPSIS}", &full[..end])
}

/// The text the laid-out file input `n` draws for `full`: `full` elided to the room between the
/// start of its text and the end of its content box, with the advances of the font and size the
/// text is laid out with. None before a layout of its text.
pub fn fit(d: &BaseDocument, n: NodeId, full: &str) -> Option<String> {
    use parley::PositionedLayoutItem;
    use skrifa::{instance::LocationRef, prelude::Size, MetadataProvider};
    if crate::store::mutant("files-unelided") {
        return None;
    }
    let node = d.get_node(n)?;
    let line = node.element_data()?.inline_layout_data.as_ref()?.layout.lines().next()?;
    let glyphs = line.items().find_map(|i| match i {
        PositionedLayoutItem::GlyphRun(g) => Some(g),
        PositionedLayoutItem::InlineBox(_) => None,
    })?;
    let l = node.final_layout();
    let room = l.size.width - l.padding.left - l.padding.right - l.border.left - l.border.right - glyphs.offset();
    // The default instance: the bundled faces and the usual system ones are not variable.
    let run = glyphs.run();
    let font = skrifa::FontRef::from_index(run.font().data.as_ref(), run.font().index).ok()?;
    let (map, metrics) = (font.charmap(), font.glyph_metrics(Size::new(run.font_size()), LocationRef::default()));
    Some(elide(full, room, |c| metrics.advance_width(map.map(c).unwrap_or_default()).unwrap_or(0.0)))
}

/// The file input that takes a drop on `n`: `n` or its nearest ancestor that is one, if it is
/// not disabled.
pub fn drop_target(d: &BaseDocument, n: NodeId) -> Option<NodeId> {
    let mut at = Some(n);
    while let Some(n) = at {
        let node = d.get_node(n)?;
        if crate::router::is_file_input(d, n) {
            return node.element_data().is_some_and(|e| !e.is_actually_disabled()).then_some(n);
        }
        at = node.parent;
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn chosen_names_one_and_counts_several() {
        let l = |n: &str| format!("1\t5\ttext/plain\t{n}");
        let shown = |lines: &[String]| chosen(lines).map(|c| c.shown);
        assert_eq!(chosen(&[]), None);
        assert_eq!(shown(&[l("a.txt")]).as_deref(), Some("a.txt"));
        assert_eq!(shown(&[l("a\tb\nc")]).as_deref(), Some("a\tb\nc"), "the name is the rest of the line");
        assert_eq!(shown(&["1\t5\t\tx".to_string()]).as_deref(), Some("x"), "no MIME");
        assert_eq!(chosen(&[l("a"), l("b"), l("c")]), Some(Chosen { shown: "3 files".into(), first: "a".into(), drawn: "3 files".into() }));
        assert_eq!(value(chosen(&[l("a"), l("b")]).as_ref()), "C:\\fakepath\\a");
        assert_eq!(value(None), "");
    }

    /// DF10: a text that does not fit keeps its longest start that fits with an ellipsis.
    #[test]
    fn elides_to_the_room() {
        let one = |_: char| 1.0;
        assert_eq!(elide("abcdef", 6.0, one), "abcdef");
        assert_eq!(elide("abcdef", 5.0, one), "abcd\u{2026}");
        assert_eq!(elide("ab\u{e9}cd", 4.0, one), "ab\u{e9}\u{2026}", "a character is not split");
        assert_eq!(elide("abc", 0.5, one), "\u{2026}");
    }

    #[test]
    fn css_strings() {
        assert_eq!(css_string("a.txt"), "\"a.txt\"");
        assert_eq!(css_string("a\"b\\c"), "\"a\\\"b\\\\c\"");
        assert_eq!(css_string("a\n1\u{7f}"), "\"a\\a 1\\7f \"");
    }
}
