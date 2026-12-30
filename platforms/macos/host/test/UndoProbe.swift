// `undoprobe LOC` (scripts/macos.sh keys, a report): which side loses undo groups and redo, the
// host or the steps' driver. The same keys go to three controls of the kind of LOC (a text-field
// or a text-area), under two drivers. It prints its own lines and decides nothing.
//
//     plain     a control the probe adds to the window: no delegate, no engine
//     reads     the same, and its text is read inside the change notification, as
//               `controlTextDidChange` does, with no engine turn
//     host      the control of LOC: the read, the engine's turn, its batch and the layout
//
//     runloop   the keys of the `key` step: `performKeyEquivalent`, `settleEvent` around it
//     events    the key downs posted to the app, taken and sent by `waitFor`
//
// All of plain, reads and host the same under one driver: the host is not the cause. Plain right
// and reads or host wrong: it is. Runloop wrong and events right: the driver is. Each line has the
// editor's own undo manager and, since the line before: groups opened and closed, undos, redos,
// change notifications, edits of the text (more edits than changes: a write that no key made) and
// the host's counted `stringValue` writes.

import AppKit

extension StepRun {
    static let probeKeyCodes: [Character: UInt16] = ["m": 46, "i": 34, "l": 37, "k": 40]

    /// Run `w` if it is the undo probe; false for any other verb.
    func undoProbeStep(_ w: [String]) throws -> Bool {
        guard w[0] == "undoprobe" else { return false }
        let (n, used) = try locate(w[1...])
        if 1 + used != w.count { throw Stop.bad }
        let isArea = n.name == Host.elementName("text-area")
        let view: NSView? = isArea ? (n.view as? NSScrollView)?.documentView : n.control as? NSTextField
        guard let own = view, let content = host.window.contentView else {
            out.line("FAIL: \(StepRun.tag(n)) (node \(n.id ?? noHandle)) is not a text-field or text-area")
            throw Stop.failed
        }
        try makeKeyWindow()
        for driver in ["runloop", "events"] {
            for subject in ["plain", "reads", "host"] {
                var added: NSView?
                var target = own
                if subject != "host" {
                    let frame = NSRect(x: 4, y: 4, width: 160, height: 24)
                    if isArea {
                        let scroll = NSTextView.scrollableTextView()
                        scroll.frame = frame
                        guard let area = scroll.documentView as? NSTextView else { continue }
                        area.isRichText = false
                        area.allowsUndo = true
                        added = scroll
                        target = area
                    } else {
                        let field = NSTextField(string: "")
                        field.frame = frame
                        added = field
                        target = field
                    }
                }
                if let added { content.addSubview(added) }
                undoKeys("\(driver) \(subject)", target, events: driver == "events", reads: subject == "reads")
                _ = host.window.makeFirstResponder(nil)
                added?.removeFromSuperview()
                _ = waitFor(0.05) { false }
                out.flush()
            }
        }
        out.line("undoprobe: end")
        return true
    }

    /// The text view that edits `view`, when it is the first responder.
    private func probeEditor(_ view: NSView) -> NSTextView? {
        let editor = (view as? NSTextField)?.currentEditor() as? NSTextView ?? view as? NSTextView
        return editor != nil && host.window.firstResponder === editor ? editor : nil
    }

    /// The read of the host's `controlTextDidChange` and `textDidChange`.
    private func probeRead(_ view: NSView) {
        if let field = view as? NSTextField { _ = field.stringValue } else { _ = (view as? NSTextView)?.string }
    }

    private func probeEdited(_ note: Notification) -> Bool {
        (note.object as? NSTextStorage)?.editedMask.contains(.editedCharacters) ?? false
    }

    /// The keys of edit-todos.steps on `target`, a line after each.
    private func undoKeys(_ tag: String, _ target: NSView, events: Bool, reads: Bool) {
        let window = host.window
        func focusEmpty() -> NSTextView? {
            _ = window.makeFirstResponder(nil)
            _ = waitFor(0.05) { false }
            guard window.makeFirstResponder(target), let editor = probeEditor(target) else { return nil }
            return editor
        }
        // Empty, with no undo history: what an earlier run left is taken away.
        if let editor = focusEmpty(), !editor.string.isEmpty {
            editor.selectAll(nil)
            editor.insertText("", replacementRange: editor.selectedRange())
        }
        guard let editor = focusEmpty(), let undo = editor.undoManager else {
            out.line("undoprobe \(tag): no focus, or an editor with no undo manager")
            return
        }
        // Level 0 with an empty history: a group that the clearing above left open is ended first.
        editor.breakUndoCoalescing()
        for _ in 0..<4 where undo.groupingLevel > 0 {
            _ = waitFor(0.1) { false }
            if undo.groupingLevel > 0 { undo.endUndoGrouping() }
        }
        undo.removeAllActions()
        let counts = NSCountedSet()
        let center = NotificationCenter.default
        var tokens: [NSObjectProtocol] = []
        let groups: [(NSNotification.Name, String)] = [
            (.NSUndoManagerDidOpenUndoGroup, "opened"), (.NSUndoManagerDidCloseUndoGroup, "closed"),
            (.NSUndoManagerDidUndoChange, "undone"), (.NSUndoManagerDidRedoChange, "redone"),
        ]
        for (name, word) in groups {
            tokens.append(center.addObserver(forName: name, object: undo, queue: nil) { _ in counts.add(word) })
        }
        tokens.append(center.addObserver(forName: NSTextStorage.didProcessEditingNotification, object: editor.textStorage, queue: nil) { note in
            if self.probeEdited(note) { counts.add("edits") }
        })
        let change = target is NSTextField ? NSControl.textDidChangeNotification : NSText.didChangeNotification
        tokens.append(center.addObserver(forName: change, object: target, queue: nil) { _ in
            counts.add("changes")
            if reads { self.probeRead(target) }
        })
        defer { tokens.forEach(center.removeObserver) }
        var writes = probe.appkit["stringValue"] ?? 0

        func report(_ key: String, _ more: String = "") {
            let now = probeEditor(target)
            let manager = now?.undoManager
            let total = probe.appkit["stringValue"] ?? 0
            let seen = ["opened", "closed", "undone", "redone", "changes", "edits"].map { "\($0) \(counts.count(for: $0))" }.joined(separator: " ")
            out.put("undoprobe \(tag): \(key): text ")
            out.quoted(now?.string ?? "(not focused)")
            out.put(" editor \(now === editor ? "same" : "other"), undo manager \(manager === undo ? "same" : "other") \(manager === window.undoManager ? "window's" : "own")")
            out.put(" level \(undo.groupingLevel) can undo \(undo.canUndo) \"\(undo.undoActionName)\" can redo \(undo.canRedo) \"\(undo.redoActionName)\"")
            out.line(" | \(seen) stringValue writes \(total - writes)\(more.isEmpty ? "" : " | " + more)")
            writes = total
            counts.removeAllObjects()
        }
        func post(_ event: NSEvent) {
            NSApp.postEvent(event, atStart: false)
            _ = waitFor(0.06) { false }
        }
        func press(_ key: String, _ event: NSEvent?) {
            guard let event, let menu = NSApp.mainMenu else { return report(key, "no key event or menu") }
            let fired = FiredItem()
            let token = center.addObserver(forName: NSMenu.didSendActionNotification, object: nil, queue: nil) { note in
                fired.item = note.userInfo?["MenuItem"] as? NSMenuItem
            }
            var took = "-"
            if events {
                post(event)
            } else {
                settleEvent()
                took = "\(menu.performKeyEquivalent(with: event))"
                settleEvent()
            }
            center.removeObserver(token)
            let item = StepRun.menuItem(menu, for: event)
            report(key, "taken \(took) fired \(fired.item?.title ?? "none") item \(item?.title ?? "none") enabled \(item?.isEnabled ?? false)")
        }

        if undo.groupingLevel != 0 || undo.canUndo || undo.canRedo {
            out.line("undoprobe \(tag): CONFOUNDED: this row starts with level \(undo.groupingLevel), can undo \(undo.canUndo), can redo \(undo.canRedo)")
        }
        report("start")
        if events {
            for c in "milk" {
                if let event = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: String(c), charactersIgnoringModifiers: String(c),
                    isARepeat: false, keyCode: StepRun.probeKeyCodes[c] ?? 0) { post(event) }
            }
        } else {
            editor.insertText("milk", replacementRange: editor.selectedRange())
        }
        report("type")
        for key in ["cmd+a", "cmd+c", "cmd+x", "cmd+v", "cmd+v", "cmd+z", "cmd+z", "cmd+z"] {
            press(key, StepRun.menuKeyEvent(key, windowNumber: window.windowNumber))
        }
        // Redo: the key as the `key` step sends it (an upper case letter), the same key with a
        // lower case letter, then the menu's action with no key.
        press("shift+cmd+z (Z)", StepRun.menuKeyEvent("shift+cmd+z", windowNumber: window.windowNumber))
        press("shift+cmd+z (z)", NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.command, .shift], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: "z", charactersIgnoringModifiers: "z", isARepeat: false, keyCode: 6))
        let sent = NSApp.sendAction(Selector(("redo:")), to: nil, from: nil)
        _ = waitFor(0.05) { false }
        report("redo:", "sent \(sent)")
    }
}
