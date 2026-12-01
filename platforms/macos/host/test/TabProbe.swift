// `tabprobe ROUND` and `tabpass WORD` (scripts/macos.sh keys, a report): real Tab keys through the
// app's events, and the first responder after each, from the window and from the first text field.
// ROUND is what the probe does, once, on a fresh start: `recalculated` calls
// `recalculateKeyViewLoop`, `automatic` sets `autorecalculatesKeyViewLoop`. `tabpass` only sends
// the Tabs again, after the steps in between changed the views: a loop that misses a new row says
// that it must be computed after a change. `tabpass end` is the last one.

import AppKit

extension StepRun {
    static let maxTabs = 8

    /// Run `w` if it is a step of the Tab probe; false for any other verb.
    func tabProbeStep(_ w: [String]) throws -> Bool {
        guard w[0] == "tabprobe" || w[0] == "tabpass" else { return false }
        if w.count != 2 { throw Stop.bad }
        let window = host.window
        if w[0] == "tabprobe" {
            loopFacts("as the host leaves it")
            try makeKeyWindow()
            switch w[1] {
            case "recalculated": window.recalculateKeyViewLoop()
            case "automatic": window.autorecalculatesKeyViewLoop = true
            default: throw Stop.bad
            }
        }
        var field: NSView?
        host.root.walk { n in if field == nil, let f = n.view as? NSTextField, f.isEditable { field = f } }
        loopFacts(w[1])
        tabs("\(w[1]), from the window", nil)
        if let field { tabs("\(w[1]), from the first text field", field) }
        if w[0] == "tabpass", w[1] == "end" { out.line("tabprobe: end") }
        out.flush()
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
