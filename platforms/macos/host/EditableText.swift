// From roc-native-macos 0039172ee21a3c4ba0ce8ea326a69dbc15502186, UPL 1.0 (see platforms/macos/LICENSE-UPL)
// The `<editable-text>` (design 0010 mac-controls 3.10, step MC-S11): a label that becomes a
// field on a click or Return. The field holds a draft. Return, Tab and the loss of the focus
// commit it (`change`, once, when the text differs); Escape drops it. In a row of a list, a
// click selects the row, and a click on the selected row edits after the double-click time.

import AppKit

final class EditableLabel: NSTextField, NSTextFieldDelegate {
    private weak var host: Host?
    private weak var node: Node?
    /// The text when the edit began; nil while the label rests.
    private var baseline: String?
    /// The app's text. The label shows it while no edit is open.
    private var value = ""
    /// `enabled={false}`: no edit begins, and an open one is dropped.
    var locked = false {
        didSet { if locked { cancel() } }
    }
    /// The background behind the text during an edit, or nil for AppKit's own.
    var ground: NSColor? { didSet { showGround() } }
    /// Each mouse press makes the edit that an earlier press waits for stale.
    private var presses = 0

    var editing: Bool { baseline != nil }
    /// The draft of an open edit.
    var draft: String? { editing ? currentEditor()?.string ?? stringValue : nil }
    /// The draft when it differs from the text the edit began with.
    var changedDraft: String? {
        guard let draft, let baseline, !draft.utf8.elementsEqual(baseline.utf8) else { return nil }
        return draft
    }

    private var inRow: Bool { enclosingTable != nil }
    private var enclosingTable: NSTableView? {
        var ancestor = superview
        while let view = ancestor {
            if let table = view as? NSTableView { return table }
            ancestor = view.superview
        }
        return nil
    }

    /// In a row, the table has the keys.
    var keyboardFocusable: Bool { !locked && !inRow }

    override var acceptsFirstResponder: Bool { editing ? super.acceptsFirstResponder : keyboardFocusable }
    // NSTextField leaves a label that is not selectable out of the Tab order.
    override var canBecomeKeyView: Bool { keyboardFocusable && window != nil && !isHiddenOrHasHiddenAncestor }

    override func keyDown(with event: NSEvent) {
        let plain = event.modifierFlags.intersection([.shift, .control, .option, .command]).isEmpty
        if !editing, keyboardFocusable, plain, event.charactersIgnoringModifiers == "\r", begin() { return }
        super.keyDown(with: event)
    }

    func connect(host: Host, node: Node) {
        self.host = host
        self.node = node
        delegate = self
        isEditable = false
        isSelectable = false
        isBordered = false
        drawsBackground = false
        lineBreakMode = .byTruncatingTail
    }

    private func showGround() {
        drawsBackground = editing && ground != nil
        if let ground { backgroundColor = ground }
    }

    /// The app's text. An open edit keeps its draft.
    func write(_ text: String) {
        value = text
        if !editing, !stringValue.utf8.elementsEqual(text.utf8) { stringValue = text }
    }

    override func mouseDown(with event: NSEvent) {
        if editing {
            super.mouseDown(with: event)
            return
        }
        presses += 1
        guard let table = enclosingTable else {
            if event.clickCount == 1, begin() { return }
            super.mouseDown(with: event)
            return
        }
        let row = table.row(for: self)
        let wasSelected = row >= 0 && table.selectedRowIndexes.contains(row)
        table.mouseDown(with: event)
        guard wasSelected, event.clickCount == 1 else { return }
        let press = presses
        DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval) { [weak self] in
            guard let self, self.presses == press else { return }
            _ = self.begin()
        }
    }

    @discardableResult
    func begin() -> Bool {
        if editing { return true }
        guard !locked, let window, window.attachedSheet == nil, !isHiddenOrHasHiddenAncestor else { return false }
        baseline = value
        isEditable = true
        isSelectable = true
        showGround()
        selectText(nil)
        if currentEditor() != nil { return true }
        _ = rest()
        return false
    }

    /// The label again. Returns the text the edit began with.
    private func rest() -> String? {
        let was = baseline
        baseline = nil
        isEditable = false
        isSelectable = false
        showGround()
        stringValue = value
        return was
    }

    /// Return: commit, and give the focus back to the table or the label.
    func commit() { finish(commit: true) }

    /// Escape, `enabled={false}` or a removal: drop the draft.
    func cancel() { finish(commit: false) }

    private func finish(commit: Bool) {
        guard let typed = draft else { return }
        let table = enclosingTable
        let wasFocused = currentEditor() != nil && window?.firstResponder === currentEditor()
        let was = rest()
        _ = abortEditing()
        if wasFocused {
            let next: NSResponder? = table ?? (keyboardFocusable ? self : nil)
            window?.makeFirstResponder(next)
        }
        if commit { tell(typed, was) }
    }

    private func tell(_ typed: String, _ was: String?) {
        guard let host, let node, let was, !typed.utf8.elementsEqual(was.utf8) else { return }
        host.dispatch("change", at: node, text: typed)
    }

    /// The focus left (Tab, a click in another field): commit.
    func controlTextDidEndEditing(_ note: Notification) {
        guard editing else { return }
        let typed = stringValue
        tell(typed, rest())
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        // The keys of a composition are the input method's.
        guard editing, !textView.hasMarkedText() else { return false }
        switch command {
        case #selector(NSResponder.cancelOperation(_:)): cancel()
        case #selector(NSResponder.insertNewline(_:)): commit()
        default: return false
        }
        return true
    }
}

extension Host {
    func makeEditableText(_ n: Node) -> NSTextField {
        let label = EditableLabel(labelWithString: "")
        label.connect(host: self, node: n)
        return label
    }
}
