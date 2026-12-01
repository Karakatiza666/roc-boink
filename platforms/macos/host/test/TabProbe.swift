// `tabprobe` (scripts/macos.sh keys, a report): real Tab keys through the app's events, and the
// first responder after each, from the window and from the first text field. Three rounds: the
// window as the host leaves it; after the probe calls `recalculateKeyViewLoop`; with
// `autorecalculatesKeyViewLoop` on. Tabs that move only in a later round name the missing call.

import AppKit

extension StepRun {
    static let maxTabs = 8

    /// Run `w` if it is the Tab probe; false for any other verb.
    func tabProbeStep(_ w: [String]) throws -> Bool {
        guard w[0] == "tabprobe" else { return false }
        if w.count != 1 { throw Stop.bad }
        let window = host.window
        loopFacts("before the window is key")
        try makeKeyWindow()
        var field: NSView?
        host.root.walk { n in if field == nil, let f = n.view as? NSTextField, f.isEditable { field = f } }
        for round in ["as is", "recalculated", "automatic"] {
            if round == "recalculated" { window.recalculateKeyViewLoop() }
            if round == "automatic" { window.autorecalculatesKeyViewLoop = true }
            loopFacts(round)
            tabs("\(round), from the window", nil)
            if let field { tabs("\(round), from the first text field", field) }
            out.flush()
        }
        out.line("tabprobe: end")
        return true
    }

    private func loopFacts(_ what: String) {
        let window = host.window
        // The chain of `nextKeyView` from the content view, by class.
        var chain: [String] = []
        var seen = Set<ObjectIdentifier>()
        var view = window.contentView?.nextKeyView
        while let v = view, seen.insert(ObjectIdentifier(v)).inserted, chain.count < StepRun.maxKeyLoop {
            chain.append(responderWord(v).word)
            view = v.nextKeyView
        }
        out.line("tabprobe \(what): full keyboard access \(NSApp.isFullKeyboardAccessEnabled), automatic \(window.autorecalculatesKeyViewLoop), initial \(StepRun.className(window.initialFirstResponder)), key \(window.isKeyWindow), first responder \(responderWord(window.firstResponder).word), nextKeyView from the content view: \(chain.isEmpty ? "nil" : chain.joined(separator: " > "))")
    }

    private func tabs(_ what: String, _ from: NSView?) {
        let window = host.window
        let taken = window.makeFirstResponder(from)
        var words = [responderWord(window.firstResponder).word + (taken ? "" : " (the focus was refused)")]
        for _ in 0..<StepRun.maxTabs {
            guard let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: "\t", charactersIgnoringModifiers: "\t",
                isARepeat: false, keyCode: 48) else { break }
            let heard = host.keysHeard
            NSApp.postEvent(event, atStart: false)
            let sent = waitFor(0.5) { host.keysHeard != heard }
            words.append(responderWord(window.firstResponder).word + (sent ? "" : " (the app did not take the key)"))
        }
        _ = window.makeFirstResponder(nil)
        out.line("tabprobe \(what): \(words.joined(separator: " > "))")
    }
}
