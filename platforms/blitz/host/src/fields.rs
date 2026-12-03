//! What a form field shows after the user edits it (docs/BOINK_CONSOLIDATE.md JF1d; the
//! render law for fields: the view is a function of the model).
//!
//! The applier keeps, for each element of a document, the model's value of each of its
//! `value` and boolean holes (`Fields::holes`): a PROP or BOOL op writes it, and a HOLE op says
//! that a mount skipped the write of a false boolean hole (the engine's `falseHole`), so a
//! box that was never checked has a model value too (behavior B1).
//!
//! **Answered edits (rule B).** An edit of a field is answered when a handler of the field
//! itself, for an event of that edit (`input`, `change`, `click`, a key event), ran in the
//! batch: `ui::run` calls `show` then. A handler on an element around the field never
//! answers it, and a field with no handler keeps what the user did. `show` writes the model's
//! value where the field shows another: the text of a text input or textarea, the checked
//! state of a checkbox or of a radio and the rest of its group (HTML 4.10.5.1.16: the same
//! `name`, form owner and tree), the option of a select (its `value` attribute written again,
//! which takes the place of the user's choice: Blitz patch 0065; DF1), and every other boolean
//! hole (`open` of `details`). It writes
//! nothing when the field already shows the model's value, nor while the field composes,
//! nor when later edits of the same pass changed the field since the edit (their batches
//! answer them).
//!
//! **The selection after an answer** (byte indices of the editor, on character boundaries):
//!
//! - accepted (the model's text is the edited one): as the edit left it;
//! - refused, or transformed to the text from before the edit: the selection from before
//!   the key (`Snap`, taken when the key reached the field), both ends and its focus end, or
//!   from before the composition for an IME commit (S1 to S4);
//! - transformed to another text: a caret at the distance from the end that the edit left
//!   (S4), clamped to the text and to a character boundary (S5).
//!
//! **Composition (I1 to I5).** While a field composes nothing is written to it: a PROP of its
//! value only sets the attribute and is held (`held`). A cleared preedit is a cancel only when
//! no commit comes in the same pass of the event loop (`cleared`, `committed`, `end_pass`):
//! then the held value shows, the caret at its end, and as a write that answers nothing it
//! ends the field's undo history. After a commit the commit's own batch decides what the field shows (the composed
//! text or the model's), and the held value is dropped; its write still ends the history.

use blitz_dom::node::TextInputData;
use blitz_dom::{BaseDocument, LocalName, NodeId, QualName, local_name, ns};
use std::collections::{HashMap, HashSet};

/// A hole's model value.
#[derive(Clone, Debug, PartialEq)]
pub enum Model {
    Text(String),
    Flag(bool),
}

/// A field's text and selection (anchor, focus) before an edit.
#[derive(Clone, Debug)]
pub struct Snap {
    pub text: String,
    pub sel: (usize, usize),
}

/// The field state of one document.
#[derive(Default)]
pub struct Fields {
    /// Element -> its holes' names and model values.
    holes: HashMap<NodeId, Vec<(LocalName, Model)>>,
    /// Text fields that compose, holding a value written meanwhile.
    pub held: HashSet<NodeId>,
    /// Text fields whose preedit was cleared in this pass of the event loop (a commit may follow).
    pub cleared: HashSet<NodeId>,
    /// Text fields that got a commit in this pass.
    pub committed: HashSet<NodeId>,
    /// Text fields -> their text and selection before the last key, or before the composition.
    pub before: HashMap<NodeId, Snap>,
}

impl Fields {
    /// The model's value of hole `name` of `n`.
    pub fn set(&mut self, n: NodeId, name: LocalName, value: Model) {
        let list = self.holes.entry(n).or_default();
        match list.iter_mut().find(|(k, _)| *k == name) {
            Some(e) => e.1 = value,
            None => list.push((name, value)),
        }
    }

    /// `n` left the document.
    pub fn forget(&mut self, n: NodeId) {
        self.holes.remove(&n);
        self.held.remove(&n);
        self.cleared.remove(&n);
        self.committed.remove(&n);
        self.before.remove(&n);
    }

    /// The model's `value` of `n`, if it has that hole.
    pub fn value(&self, n: NodeId) -> Option<&str> {
        self.holes.get(&n)?.iter().find_map(|(k, v)| match v {
            Model::Text(t) if *k == local_name!("value") => Some(t.as_str()),
            _ => None,
        })
    }

    /// The model's flags of `n`'s boolean holes.
    pub fn flags(&self, n: NodeId) -> Vec<(LocalName, bool)> {
        self.holes.get(&n).map_or(Vec::new(), |l| l.iter().filter_map(|(k, v)| if let Model::Flag(f) = v { Some((k.clone(), *f)) } else { None }).collect())
    }

    /// The field composes, or its preedit was cleared in this pass (a commit may still come).
    pub fn composing(&self, n: NodeId, t: &TextInputData) -> bool {
        t.editor.is_composing() || self.cleared.contains(&n)
    }
}

/// The editor's selection (anchor, focus), byte indices.
pub fn selection(t: &TextInputData) -> (usize, usize) {
    let s = t.editor.raw_selection();
    (s.anchor().index(), s.focus().index())
}

/// Index `i` clamped to `text` and moved back to a character boundary (S5).
fn clamp(text: &str, i: usize) -> usize {
    let mut i = i.min(text.len());
    while !text.is_char_boundary(i) {
        i -= 1;
    }
    i
}

/// Take the snapshot of the focused text field of `doc` before an event that may edit it: its
/// text and selection, unless it composes (then the snapshot from before the composition stays).
pub fn note_before(doc: &BaseDocument, fields: &mut Fields) {
    let Some(f) = doc.get_focussed_node_id() else { return };
    let Some(t) = doc.get_node(f).and_then(|n| n.element_data()).and_then(|e| e.text_input_data()) else { return };
    if fields.composing(f, t) {
        return;
    }
    fields.before.insert(f, Snap { text: t.editor.text().to_string(), sel: selection(t) });
}

/// An edit the router saw in a batch: the field, the data of its event (the text, or
/// "true"/"false"), and the selection the edit left in a text field.
#[derive(Clone, Debug, PartialEq)]
pub struct Edit {
    pub node: NodeId,
    pub data: String,
    pub sel: Option<(usize, usize)>,
}

/// The radios of `n`'s group (HTML 4.10.5.1.16: the same `name`, the same form owner, the same
/// tree), `n` among them; none when `n` is not a radio with a name.
fn radio_group(doc: &BaseDocument, n: NodeId) -> Vec<NodeId> {
    let radio = |x: NodeId| doc.get_node(x).and_then(|d| d.element_data()).filter(|e| e.name.ns == ns!(html) && &*e.name.local == "input" && e.attr(local_name!("type")).is_some_and(|t| t.eq_ignore_ascii_case("radio")));
    let Some(name) = radio(n).and_then(|e| e.attr(local_name!("name"))).filter(|s| !s.is_empty()).map(str::to_string) else { return Vec::new() };
    let owner = form_owner(doc, n);
    let root = tree_root(doc, n);
    let mut out = Vec::new();
    let mut stack = vec![root];
    while let Some(x) = stack.pop() {
        if radio(x).is_some_and(|e| e.attr(local_name!("name")) == Some(name.as_str())) && form_owner(doc, x) == owner {
            out.push(x);
        }
        if let Some(node) = doc.get_node(x) {
            stack.extend(node.children.iter().rev());
        }
    }
    out
}

fn tree_root(doc: &BaseDocument, n: NodeId) -> NodeId {
    let mut at = n;
    while let Some(p) = doc.get_node(at).and_then(|x| x.parent) {
        at = p;
    }
    at
}

/// The form owner of a form control: the element its `form` attribute names, else the
/// nearest `form` around it.
fn form_owner(doc: &BaseDocument, n: NodeId) -> Option<NodeId> {
    let el = doc.get_node(n)?.element_data()?;
    if let Some(id) = el.attr(local_name!("form")) {
        let mut stack = vec![tree_root(doc, n)];
        while let Some(x) = stack.pop() {
            let Some(node) = doc.get_node(x) else { continue };
            if node.element_data().is_some_and(|e| e.name.ns == ns!(html) && &*e.name.local == "form" && e.attr(local_name!("id")) == Some(id)) {
                return Some(x);
            }
            stack.extend(node.children.iter().rev());
        }
        return None;
    }
    let mut at = doc.get_node(n)?.parent;
    while let Some(x) = at {
        let node = doc.get_node(x)?;
        if node.element_data().is_some_and(|e| e.name.ns == ns!(html) && &*e.name.local == "form") {
            return Some(x);
        }
        at = node.parent;
    }
    None
}

/// Write `text` as the value of text field or select `n` (the editor gets it; an open answer
/// joins it; a select forgets the user's choice).
fn write_text(doc: &mut BaseDocument, n: NodeId, text: &str) {
    doc.mutate().set_attribute(n, QualName::new(None, ns!(), local_name!("value")), text);
}

/// Put the selection of text field `n` at (`anchor`, `focus`), clamped to its text and to
/// character boundaries; nothing when it is there. True when it moved.
fn select(doc: &mut BaseDocument, n: NodeId, anchor: usize, focus: usize) -> bool {
    let Some(t) = doc.get_node(n).and_then(|x| x.element_data()).and_then(|e| e.text_input_data()) else { return false };
    let text = t.editor.raw_text();
    let (a, f) = (clamp(text, anchor), clamp(text, focus));
    if selection(t) == (a, f) {
        return false;
    }
    doc.with_text_input(n, |mut d| d.select_byte_range(a, f));
    true
}

/// Show the model's value in field `e.node` of `doc` after its answered edit `e` (rule B), with
/// the selection the module doc gives. True when something changed (the document repaints).
pub fn show(doc: &mut BaseDocument, fields: &mut Fields, e: &Edit) -> bool {
    let n = e.node;
    let Some(el) = doc.get_node(n).and_then(|x| x.element_data()) else { return false };
    if let Some(t) = el.text_input_data() {
        let Some(model) = fields.value(n).map(str::to_string) else { return false };
        // I1: nothing while it composes.
        if fields.composing(n, t) {
            return false;
        }
        // A later edit of this pass changed it since: that edit's batch answers it.
        let now = t.editor.text().to_string();
        if now != model && now != e.data {
            return false;
        }
        let mut changed = false;
        if now != model {
            write_text(doc, n, &model);
            changed = true;
        }
        if model == e.data {
            return changed;
        }
        let moved = match fields.before.get(&n).cloned() {
            // The spec gate's host mutants: the caret at its offset in the edited text; the
            // selection not restored after a forward delete or a replaced selection.
            Some(b) if b.text == model && crate::store::mutant("refused-caret-at-offset") => {
                let at = e.sel.map_or(0, |s| s.1);
                select(doc, n, at, at)
            }
            Some(b) if b.text == model && crate::store::mutant("refused-delete-selection-lost") && (b.sel.0 != b.sel.1 || e.sel == Some(b.sel)) => false,
            // Refused, or transformed to the text from before the edit: the selection from
            // before the key or the composition (S1 to S4).
            Some(b) if b.text == model => select(doc, n, b.sel.0, b.sel.1),
            // Transformed: the caret keeps its distance from the end of the edited text (S4).
            _ => {
                let caret = e.sel.map_or(e.data.len(), |s| s.1).min(e.data.len());
                let at = model.len().saturating_sub(e.data.len() - caret);
                select(doc, n, at, at)
            }
        };
        return changed | moved;
    }
    // A select shows the model's option (DF1): its `value` attribute written again. Nothing when
    // it shows that option, or a later edit of this pass changed it.
    if let Some(now) = doc.select_value(n) {
        let Some(model) = fields.value(n).map(str::to_string) else { return false };
        if now == model || now != e.data || crate::store::mutant("select-no-write-back") {
            return false;
        }
        write_text(doc, n, &model);
        return true;
    }
    // A box shows the state its event had, unless a later edit of this pass changed it.
    if let Some(c) = el.checkbox_input_checked() {
        if !e.data.is_empty() && c.to_string() != e.data {
            return false;
        }
    }
    let mut group = radio_group(doc, n);
    if group.is_empty() {
        group.push(n);
    }
    let mut changed = false;
    for x in group {
        for (name, on) in fields.flags(x) {
            changed |= show_flag(doc, x, name, on);
        }
    }
    changed
}

/// Boolean hole `name` of `n` shows `on`, the model's value. True when it changed.
fn show_flag(doc: &mut BaseDocument, n: NodeId, name: LocalName, on: bool) -> bool {
    let Some(el) = doc.get_node(n).and_then(|x| x.element_data()) else { return false };
    let checked = name == local_name!("checked") && el.checkbox_input_checked().is_some();
    let shown = if checked { el.checkbox_input_checked() == Some(true) } else { el.attr(name.clone()).is_some() };
    if shown == on {
        return false;
    }
    // As a BOOL op (`blitzview.rs`): the attribute (its restyle), then the checked state.
    let q = QualName::new(None, ns!(), name);
    let mut m = doc.mutate();
    if on {
        m.set_attribute(n, q, "");
    } else {
        m.clear_attribute(n, q);
    }
    if checked {
        if let Some(el) = m.doc.get_node_mut(n).and_then(|x| x.element_data_mut()) {
            el.set_checkbox_input_checked(on);
        }
    }
    true
}

/// The end of a pass of the event loop (the window's turn, a harness step): each field whose
/// composition ended in it. A cleared preedit with no commit in the pass was a cancel: the
/// value held meanwhile shows now (I3) and, as a write that answers nothing, ends the undo
/// history. After a commit the held value is dropped (I4: the commit's batch showed the
/// composed text or the model's), and the history ends too. True when something changed.
pub fn end_pass(doc: &mut BaseDocument, fields: &mut Fields) -> bool {
    let mut nodes: Vec<NodeId> = fields.held.iter().chain(&fields.cleared).chain(&fields.committed).copied().collect();
    if nodes.is_empty() {
        return false;
    }
    nodes.sort();
    nodes.dedup();
    let mut changed = false;
    for n in nodes {
        let committed = fields.committed.remove(&n);
        fields.cleared.remove(&n);
        let Some(t) = doc.get_node_mut(n).and_then(|x| x.element_data_mut()).and_then(|e| e.text_input_data_mut()) else {
            fields.held.remove(&n);
            continue;
        };
        if committed && fields.held.remove(&n) {
            t.end_history();
            continue;
        }
        if t.editor.is_composing() || !fields.held.remove(&n) {
            continue;
        }
        let now = t.editor.text().to_string();
        if let Some(model) = fields.value(n).map(str::to_string).filter(|m| *m != now) {
            // A write from elsewhere: the caret at the end of the new value, as a script's
            // `value` write does (HTML 4.10.5.4).
            write_text(doc, n, &model);
            select(doc, n, model.len(), model.len());
            changed = true;
        }
    }
    changed
}
