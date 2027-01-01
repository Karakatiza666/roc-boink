// The editing steps of the test build's step mode (step M4, C6): `type`, `select` and
// `caret` on a text field, through its field editor, as linux_host.zig names them; and the
// Edit menu steps (runner QA item 1), which the Linux test host does not have (it has no menu).
//
//     type LOC "TEXT"   the field gets the focus (first responder, the caret at the end of
//                       its text) unless it has it; TEXT goes in at the caret through the
//                       field editor (`insertText`), as a key press puts it there, so the
//                       field sends `input` (controlTextDidChange) and the engine writes the
//                       value back
//     select LOC N      the field gets the focus, then the caret goes to N
//     caret LOC         `caret focused N` (`N+L` for a selection of L) when the field's
//                       field editor is the window's first responder, else `caret not focused`
//
// C6 holds when the engine's echo of the typed value is skipped (an equal value write) and
// so the caret stays where the typing left it, also in the middle of the text.
//
// Each of these steps also takes a `text-area` (its NSTextView), on the Mac only. The Edit
// menu steps print their own lines and no `=` line:
//
//     key-window        the window becomes the key window of the active app (a step run
//                       otherwise never takes the keyboard focus), so a menu action with a
//                       nil target finds the focused field; `window key`, or a failed step
//     focus LOC         the text field or text area gets the focus, the caret at the end
//     key WORD          a key down of WORD (`cmd+c`, `shift+cmd+z`) through the main menu's
//                       `performKeyEquivalent`, as the menu bar takes a key equivalent;
//                       `menu ACTION` names the action of the item it fired (`copy:`), and a
//                       key no enabled item takes is a failed step. Before and after it the
//                       run loop runs once, so the undo manager closes its group per key, as
//                       it does per event
//     pasteboard        `pasteboard "TEXT"`: the general pasteboard's string, or `pasteboard none`
//     set-pasteboard "TEXT"   the general pasteboard holds TEXT
//     value LOC         `value "VIEW" model "MODEL"`: the text the control shows (its field
//                       editor's while it edits), and the value the engine last wrote to it
//
// The undo manager, the key window and the first responder of each key go to stderr.

import AppKit

extension StepRun {
    /// The editing steps that print no `=` line.
    static let quietEditVerbs: Set<String> = ["key-window", "focus", "key", "pasteboard", "set-pasteboard", "value"]

    /// Run `w` if it is an editing step; false for any other verb.
    func editStep(_ w: [String]) throws -> Bool {
        switch w[0] {
        case "type":
            if w.count < 3 || !StepRun.isQuoted(w[w.count - 1]) { throw Stop.bad }
            let (n, used) = try locate(w[1..<(w.count - 1)])
            if 1 + used + 1 != w.count { throw Stop.bad }
            let editor = try focus(n)
            editor.insertText(StepRun.unquoted(w[w.count - 1]), replacementRange: editor.selectedRange())
        case "select":
            if w.count < 3 { throw Stop.bad }
            let (n, used) = try locate(w[1..<(w.count - 1)])
            guard 1 + used + 1 == w.count, let at = Int(w[w.count - 1]), at >= 0 else { throw Stop.bad }
            let editor = try focus(n)
            let length = (editor.string as NSString).length
            if at > length {
                out.line("FAIL: caret \(at) is past the value's \(length)")
                throw Stop.failed
            }
            editor.setSelectedRange(NSRange(location: at, length: 0))
        case "caret":
            let (n, used) = try locate(w[1...])
            if 1 + used != w.count { throw Stop.bad }
            guard let editor = focusedEditor(n) else {
                out.line("caret not focused")
                return true
            }
            let r = editor.selectedRange()
            out.line(r.length == 0 ? "caret focused \(r.location)" : "caret focused \(r.location)+\(r.length)")
        case "key-window":
            if w.count != 1 { throw Stop.bad }
            try makeKeyWindow()
            out.line("window key")
        case "focus":
            let (n, used) = try locate(w[1...])
            if 1 + used != w.count { throw Stop.bad }
            _ = try focus(n)
        case "key":
            if w.count != 2 { throw Stop.bad }
            try menuKey(w[1])
        case "pasteboard":
            if w.count != 1 { throw Stop.bad }
            if let s = NSPasteboard.general.string(forType: .string) {
                out.put("pasteboard ")
                out.quoted(s)
                out.put("\n")
            } else {
                out.line("pasteboard none")
            }
        case "set-pasteboard":
            if w.count != 2 || !StepRun.isQuoted(w[1]) { throw Stop.bad }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(StepRun.unquoted(w[1]), forType: .string)
        case "value":
            let (n, used) = try locate(w[1...])
            if 1 + used != w.count { throw Stop.bad }
            out.put("value ")
            out.quoted(masked(n, try shown(n)))
            if let model = n.attrs["value"] {
                out.put(" model ")
                out.quoted(masked(n, model))
                out.put("\n")
            } else {
                out.line(" model none")
            }
        default:
            return false
        }
        return true
    }

    /// The text view that edits node `n`: a text field's field editor (while it edits), or
    /// a text area's own text view.
    private func editorView(_ n: Node) -> NSTextView? {
        if Host.textFieldNames.contains(n.name ?? ""), let field = n.control as? NSTextField {
            return field.currentEditor() as? NSTextView
        }
        if n.name == Host.elementName("text-area"), let scroll = n.view as? NSScrollView {
            return scroll.documentView as? NSTextView
        }
        return nil
    }

    /// The text view of node `n` when it is the window's first responder.
    private func focusedEditor(_ n: Node) -> NSTextView? {
        guard let editor = editorView(n), host.window.firstResponder === editor else { return nil }
        return editor
    }

    /// The text node `n`'s control shows.
    private func shown(_ n: Node) throws -> String {
        if let editor = editorView(n) { return editor.string }
        if let field = n.control as? NSTextField { return field.stringValue }
        out.line("FAIL: \(StepRun.tag(n)) (node \(n.id ?? noHandle)) is not a text-field or text-area")
        throw Stop.failed
    }

    /// The text view of the text field or text area `n`, which gets the focus with the caret
    /// at the end of its text unless it has it.
    private func focus(_ n: Node) throws -> NSTextView {
        let isField = Host.textFieldNames.contains(n.name ?? "")
        let isArea = n.name == Host.elementName("text-area")
        if let editor = focusedEditor(n) { return editor }
        var target: NSView?
        if isField, let field = n.control as? NSTextField, field.isEditable { target = field }
        if isArea, let editor = editorView(n), editor.isEditable { target = editor }
        guard let view = target else {
            out.line("FAIL: \(StepRun.tag(n)) (node \(n.id ?? noHandle)) is not a text-field or text-area")
            throw Stop.failed
        }
        guard host.window.makeFirstResponder(view), let editor = focusedEditor(n) else {
            out.line("FAIL: \(StepRun.tag(n)) (node \(n.id ?? noHandle)) does not take the focus")
            throw Stop.failed
        }
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
        return editor
    }

    // MARK: The Edit menu

    /// What decides whether the app can become active, for the log of a failed `key-window`.
    func activationFacts() -> String {
        let me = NSRunningApplication.current
        let front = NSWorkspace.shared.frontmostApplication
        let policy: String
        switch NSApp.activationPolicy() {
        case .regular: policy = "regular"
        case .accessory: policy = "accessory"
        case .prohibited: policy = "prohibited"
        @unknown default: policy = "unknown"
        }
        let window = host.window
        return "policy \(policy), finished launching \(me.isFinishedLaunching), frontmost \(front?.localizedName ?? "none") (\(front?.bundleIdentifier ?? "no bundle")), bundle \(Bundle.main.bundleIdentifier ?? "none"), hidden \(NSApp.isHidden), can become key \(window.canBecomeKey), visible \(window.isVisible), on the active space \(window.isOnActiveSpace), occlusion visible \(window.occlusionState.contains(.visible)), screen \(StepRun.sizeWord(window.screen?.frame.size))"
    }

    /// The window becomes key in the active app, within 5 s of events: activation is
    /// cooperative and arrives as an event, so `waitFor` takes and sends events.
    func makeKeyWindow() throws {
        let window = host.window
        if !window.isKeyWindow {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            fputs("boink-macos: before activation: \(activationFacts())\n", __stderrp)
            _ = waitFor(5) {
                // The app became active with no key window: the window asks again.
                if NSApp.isActive, !window.isKeyWindow { window.makeKey() }
                return window.isKeyWindow
            }
        }
        fputs("boink-macos: key window \(window.isKeyWindow), app active \(NSApp.isActive), first responder \(StepRun.className(window.firstResponder))\n", __stderrp)
        if !window.isKeyWindow {
            fputs("boink-macos: after 5 s: \(activationFacts())\n", __stderrp)
            out.line("FAIL: the window did not become key in 5 s (app active \(NSApp.isActive))")
            throw Stop.failed
        }
    }

    /// The class name of an object, for the log.
    static func className(_ o: AnyObject?) -> String {
        guard let o else { return "nil" }
        return NSStringFromClass(type(of: o))
    }

    /// Let the run loop run once, as between two events: the undo manager closes the group
    /// that the last action opened (`groupsByEvent`), and typing stops coalescing.
    func settleEvent() {
        (host.window.firstResponder as? NSTextView)?.breakUndoCoalescing()
        RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
    }

    /// The item of `menu` (or of a submenu) whose key equivalent is that of `event`, for the log.
    static func menuItem(_ menu: NSMenu, for event: NSEvent) -> NSMenuItem? {
        let mask: NSEvent.ModifierFlags = [.command, .shift, .option, .control]
        let flags = event.modifierFlags.intersection(mask)
        let key = (event.charactersIgnoringModifiers ?? "").lowercased()
        for item in menu.items {
            if let sub = item.submenu, let found = menuItem(sub, for: event) { return found }
            if item.keyEquivalent.lowercased() == key, !key.isEmpty, item.keyEquivalentModifierMask.intersection(mask) == flags { return item }
        }
        return nil
    }

    /// The ANSI key codes of the letters of the Edit and window shortcuts: the code a
    /// keyboard sends, for AppKit's key equivalent matching.
    static let letterCodes: [String: UInt16] = ["a": 0, "z": 6, "x": 7, "c": 8, "v": 9, "q": 12, "w": 13, "m": 46, "f": 3]

    /// A key down of `word` as a keyboard sends it: a letter's key code, and with Shift held
    /// an upper case letter (Shift-Command-Z is "Z").
    static func menuKeyEvent(_ word: String, windowNumber: Int) -> NSEvent? {
        guard let base = keyEvent(word, windowNumber: windowNumber), let key = base.charactersIgnoringModifiers else { return nil }
        var chars = base.modifierFlags.contains(.shift) ? key.uppercased() : key
        // A named key's character (the Delete key sends DEL, not the equivalent's backspace).
        if let special = Menus.keyCharacters[key] { chars = key == "delete" ? "\u{7f}" : special }
        return NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: base.modifierFlags, timestamp: base.timestamp,
            windowNumber: windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars,
            isARepeat: false, keyCode: letterCodes[key] ?? base.keyCode)
    }

    /// `event` with backspace as its character, the key equivalent of a Delete key item.
    static func backspaceEvent(_ event: NSEvent) -> NSEvent? {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: event.modifierFlags, timestamp: event.timestamp,
            windowNumber: event.windowNumber, context: nil, characters: "\u{8}", charactersIgnoringModifiers: "\u{8}",
            isARepeat: false, keyCode: event.keyCode)
    }

    /// `key WORD`: the key equivalent through the main menu.
    func menuKey(_ word: String) throws {
        guard let menu = NSApp.mainMenu else {
            out.line("FAIL: key \(word): the app has no main menu")
            throw Stop.failed
        }
        guard let event = StepRun.menuKeyEvent(word, windowNumber: host.window.windowNumber) else {
            out.line("FAIL: key \(word): no key event")
            throw Stop.failed
        }
        settleEvent()
        // The item AppKit reports it fired.
        let seen = FiredItem()
        let token = NotificationCenter.default.addObserver(forName: NSMenu.didSendActionNotification, object: nil, queue: nil) { note in
            seen.item = note.userInfo?["MenuItem"] as? NSMenuItem
        }
        let matched = StepRun.menuItem(menu, for: event)
        let took = menu.performKeyEquivalent(with: event)
        NotificationCenter.default.removeObserver(token)
        let fired = seen.item
        settleEvent()
        let undo = host.window.undoManager
        fputs("boink-macos: key \(word): taken \(took), item \(matched.map { "\"\($0.title)\"" } ?? "none"), fired \(fired.map { "\"\($0.title)\"" } ?? "none"), key window \(host.window.isKeyWindow), first responder \(StepRun.className(host.window.firstResponder)), undo level \(undo?.groupingLevel ?? -1) can undo \(undo?.canUndo ?? false) \"\(undo?.undoActionName ?? "")\" can redo \(undo?.canRedo ?? false) \"\(undo?.redoActionName ?? "")\"\n", __stderrp)
        guard took, let item = fired ?? matched, let action = item.action else {
            out.line("FAIL: key \(word): no enabled menu item took it")
            throw Stop.failed
        }
        out.line("menu \(NSStringFromSelector(action))")
    }
}

/// The menu item a `didSendAction` notification named (the observer's block writes it).
final class FiredItem {
    var item: NSMenuItem?
}
