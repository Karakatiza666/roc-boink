// From roc-native-macos 0039172ee21a3c4ba0ce8ea326a69dbc15502186, UPL 1.0 (see platforms/macos/LICENSE-UPL)
// The caret control of `<text-field>` and `<text-area>` (design 0010 mac-controls 3.10, step
// MC-S11): `selection={{ start, end }}` in Unicode scalars (`ScalarSelection`, TextEditing.swift)
// puts the app's selection in the field, and `onselectionchange` hears the user's.

import AppKit

/// A text field with a `selection`: the field editor comes with the focus, so the app's
/// selection goes in then.
final class CaretField: NSTextField {
    var focused: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        let took = super.becomeFirstResponder()
        if took { focused?() }
        return took
    }
}

extension Host {
    /// Hear the selection of every editor from now on.
    func watchSelections() {
        if watchingSelections { return }
        watchingSelections = true
        NotificationCenter.default.addObserver(self, selector: #selector(textSelectionChanged(_:)),
                                               name: NSTextView.didChangeSelectionNotification, object: nil)
    }

    /// Put the node's `selection` in its editor, if it has one now. It goes after the value.
    func applySelection(_ n: Node) {
        guard let word = n.attrs["selection"], let editor = textEditor(of: n), !editor.hasMarkedText() else { return }
        let range = ScalarSelection(word: word).range(in: editor.string)
        let now = editor.selectedRange()
        if now.location == range.location, now.length == range.length { return }
        // Not the user's: the app is not told of it.
        n.toldSelection = ScalarSelection(range: range, in: editor.string).word
        editor.setSelectedRange(range)
    }

    /// The node whose text `editor` edits.
    private func editedByEditor(_ editor: NSTextView) -> Node? {
        if editor.isFieldEditor {
            return (editor.delegate as? NSTextField).flatMap { byView[ObjectIdentifier($0)] }
        }
        return byView[ObjectIdentifier(editor)]
    }

    /// The user moved the caret or selected text. The event waits one pass of the run loop, so
    /// the `input` of the same key is before it.
    @objc func textSelectionChanged(_ note: Notification) {
        guard let editor = note.object as? NSTextView, let n = editedByEditor(editor),
              n.listeners["selectionchange"] != nil else { return }
        DispatchQueue.main.async { [weak self, weak n, weak editor] in
            guard let self, let n, let editor, self.editedByEditor(editor) === n, !editor.hasMarkedText() else { return }
            self.tellSelection(of: n, in: editor)
        }
    }

    func tellSelection(of n: Node, in editor: NSTextView) {
        let word = ScalarSelection(range: editor.selectedRange(), in: editor.string).word
        if n.toldSelection == word { return }
        n.toldSelection = word
        dispatch("selectionchange", at: n, text: word)
    }
}
