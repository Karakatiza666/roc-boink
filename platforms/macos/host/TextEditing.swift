// From roc-native-macos 0039172ee21a3c4ba0ce8ea326a69dbc15502186, UPL 1.0 (see platforms/macos/LICENSE-UPL)
// The input method rule of the text controls (design 0010 mac-controls 3.9, step MC-S9): the
// rule of docs/RECIPES.md "Form fields" for every platform. While an input method composes in a
// text field, search field, combo box or text area (its editor has marked text), the control
// sends no `input` and the host writes no value to it. The end of the composition is one
// `input` with the whole text (a commit), or none when the text is as it was before (a cancel).
// A value that the app writes during the composition is held: a cancel shows it, and after a
// commit the control shows the committed text or the app's newest value, never parts of both.
//
// Keys of a composition go to the input method: a text field does not submit on its Return
// (Views.swift `doCommandBy`), and no `shortcut` hears them (Shortcuts.swift `hearKey`).

import AppKit

/// The offsets of a selection count Unicode scalars. AppKit counts UTF-16 code units.
struct ScalarSelection: Equatable {
    let start: UInt64
    let end: UInt64

    var word: String { "\(start),\(end)" }

    init(_ a: UInt64, _ b: UInt64) {
        start = min(a, b)
        end = max(a, b)
    }

    init(word: String) {
        let ends = word.split(separator: ",", omittingEmptySubsequences: false)
        guard ends.count == 2, let a = UInt64(ends[0]), let b = UInt64(ends[1]) else {
            fatal("a text selection needs two unsigned scalar offsets")
        }
        self.init(a, b)
    }

    init(range: NSRange, in text: String) {
        let length = text.utf16.count
        let low = min(length, max(0, range.location))
        let high = low + min(length - low, max(0, range.length))
        func scalar(_ offset: Int) -> UInt64 {
            let i = String.Index(utf16Offset: offset, in: text)
            // A range supplied by an input method may split a surrogate pair.
            let boundary = i.samePosition(in: text.unicodeScalars) ??
                String.Index(utf16Offset: offset - 1, in: text)
            return UInt64(text.unicodeScalars.distance(from: text.startIndex, to: boundary))
        }
        let first = scalar(low)
        self.init(first, high == low ? first : scalar(high))
    }

    func range(in text: String) -> NSRange {
        let scalars = text.unicodeScalars
        func offset(_ count: UInt64) -> Int {
            let i = scalars.index(scalars.startIndex, offsetBy: Int(clamping: count),
                                  limitedBy: scalars.endIndex) ?? scalars.endIndex
            return i.utf16Offset(in: text)
        }
        let lo = offset(start)
        return Self.aligned(lo, start == end ? lo : offset(end), in: text)
    }

    /// Never split a composed sequence. Keep a collapsed caret collapsed.
    static func aligned(_ low: Int, _ high: Int, in text: String) -> NSRange {
        let value = text as NSString
        func edge(_ i: Int, trailing: Bool) -> Int {
            if i == 0 || i >= value.length { return i }
            let cluster = value.rangeOfComposedCharacterSequence(at: i)
            return trailing && cluster.location < i ? NSMaxRange(cluster) : cluster.location
        }
        let lo = edge(low, trailing: low == high)
        let hi = low == high ? lo : edge(high, trailing: true)
        return NSRange(location: lo, length: hi - lo)
    }

    static func preserving(_ range: NSRange, oldLength: Int, in text: String) -> NSRange {
        let length = text.utf16.count
        let low = min(oldLength, max(0, range.location))
        let high = low + min(oldLength - low, max(0, range.length))
        return aligned(max(0, length - (oldLength - low)), max(0, length - (oldLength - high)), in: text)
    }
}

/// One composition of an input method in a text control, from the first change with marked
/// text to its commit or cancel (`Host.compositions`).
final class TextEditing {
    weak var node: Node?
    /// The control's text without the marked text, when the composition began: an end with
    /// this text is a cancel.
    let before: String
    /// The app wrote a value during the composition (`holdsValue`); `node.attrs["value"]` has it.
    var held = false
    /// The marked text went away with the text as it was before. A commit may still follow in
    /// the same pass of the run loop (a cleared preedit, then the commit): the composition
    /// ends as a cancel only on the next pass.
    var ending = false

    init(_ node: Node, before: String) {
        self.node = node
        self.before = before
    }

    func isBefore(_ text: String) -> Bool { before.utf8.elementsEqual(text.utf8) }
}

extension Host {
    /// The composition under way in node `n`'s control, if any.
    func composition(of n: Node) -> TextEditing? {
        let key = ObjectIdentifier(n)
        guard let c = compositions[key] else { return nil }
        if c.node !== n {
            compositions.removeValue(forKey: key)
            return nil
        }
        return c
    }

    /// The text view that edits node `n`: a text field's field editor while it edits, or a
    /// text area's own text view.
    func textEditor(of n: Node) -> NSTextView? {
        if let field = n.control as? NSTextField { return field.currentEditor() as? NSTextView }
        if n.name == Host.elementName("text-area") { return (n.view as? NSScrollView)?.documentView as? NSTextView }
        return nil
    }

    /// The text that node `n`'s control shows. While a field edits, its editor's text: reading
    /// `stringValue` then would validate the editing, which can end a composition.
    func shownText(of n: Node) -> String {
        if let editor = textEditor(of: n) { return editor.string }
        return (n.control as? NSTextField)?.stringValue ?? ""
    }

    /// A change of the text in node `n`'s control (`controlTextDidChange`, `textDidChange`).
    /// `report` sends the text as the app's edit (`input`). It is not called while the input
    /// method composes, nor for a cancel.
    func textChanged(at n: Node, in editor: NSTextView?, report: (String) -> Void) {
        guard let editor else {
            report(shownText(of: n))
            return
        }
        if editor.hasMarkedText() {
            if let c = composition(of: n) {
                c.ending = false
            } else {
                let before = (editor.string as NSString).replacingCharacters(in: editor.markedRange(), with: "")
                compositions[ObjectIdentifier(n)] = TextEditing(n, before: before)
            }
            return
        }
        guard let c = composition(of: n) else {
            report(editor.string)
            return
        }
        if c.isBefore(editor.string) {
            guard !c.ending else { return }
            c.ending = true
            DispatchQueue.main.async { [weak self, weak n] in
                guard let self, let n, self.composition(of: n) === c, c.ending else { return }
                self.endComposition(of: n)
            }
            return
        }
        compositions.removeValue(forKey: ObjectIdentifier(n))
        report(editor.string)
        if c.held { showModelValue(at: n) }
    }

    /// The composition of node `n` is over, with the text the control shows now: a commit when
    /// the text changed (one `input`), else a cancel. A held value then shows.
    func endComposition(of n: Node) {
        guard let c = composition(of: n) else { return }
        compositions.removeValue(forKey: ObjectIdentifier(n))
        let text = shownText(of: n)
        if !c.isBefore(text) {
            (n.control as? SearchField)?.reported = text
            dispatch("input", at: n, text: text)
        }
        if c.held { showModelValue(at: n) }
    }

    /// Commit node `n`'s composition before a change that would lose it: the field goes
    /// disabled, or a `secure={Bool}` field swaps its kind (upstream 0.1.0, "survive updates and
    /// disabling").
    func commitComposition(of n: Node) {
        guard composition(of: n) != nil else { return }
        if let editor = textEditor(of: n), editor.hasMarkedText() { editor.unmarkText() }
        endComposition(of: n)
    }

    /// True when node `n` composes, so a value the app writes now is held, not shown
    /// (`applyAttr` of `value`).
    func holdsValue(of n: Node) -> Bool {
        guard let c = composition(of: n) else { return false }
        if !c.ending, textEditor(of: n)?.hasMarkedText() != true {
            // AppKit ended the composition and told no delegate (the focus left): it is over.
            compositions.removeValue(forKey: ObjectIdentifier(n))
            return false
        }
        c.held = true
        return true
    }

    /// After the turn of a commit or at a cancel: the control shows the app's newest value. In
    /// a batch, the commit's `input` waits in the queue, so this waits for the next pass.
    func showModelValue(at n: Node) {
        if applying {
            DispatchQueue.main.async { [weak self, weak n] in
                guard let self, let n, n.view != nil else { return }
                self.showModelValue(at: n)
            }
            return
        }
        let value = n.attrs["value"] ?? ""
        guard let editor = textEditor(of: n) else {
            applyAttr(n, "value", value)
            return
        }
        let old = editor.string
        if old.utf8.elementsEqual(value.utf8) { return }
        // The caret keeps its distance from the end, as after a transformed edit.
        let selection = editor.selectedRange()
        appkitCount("stringValue")
        editor.string = value
        editor.setSelectedRange(ScalarSelection.preserving(selection, oldLength: old.utf16.count, in: value))
        (n.control as? SearchField)?.reported = value
    }

    /// The window's first responder is an editor with marked text: its keys are the input
    /// method's.
    func composingKeys() -> Bool {
        [window.firstResponder, NSApp.keyWindow?.firstResponder].contains { ($0 as? NSTextView)?.hasMarkedText() == true }
    }
}
