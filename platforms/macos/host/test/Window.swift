// The window steps of the test build's step mode (runner QA item 2): the key view loop, a
// resize, full screen and close, through the window's own API (no window server events).
// The Linux test host has none of them. Each prints its own lines and no `=` line.
//
//     keyloop           `keyloop A > B > ...`: from the window itself as first responder,
//                       `selectNextKeyView` until a view comes again (at most 64): each first
//                       responder as its element's tag and text (`text-field "What needs to
//                       be done?"`), `?CLASS` for a view of no element; `keyloop empty` when
//                       no view takes the focus. Full Keyboard Access (AppleKeyboardUIMode)
//                       decides whether buttons are in the loop; the log has it
//     resize W H        the window's content gets the size W x H (`setContentSize`), then a
//                       layout: `resize W H: content WxH, page WxH`; the step fails unless
//                       the content and the page (the scroll view over the document) are W x H
//     fullscreen        `toggleFullScreen`, then the run loop until the window is in full
//                       screen (at most 5 s), and back: `fullscreen on: content WxH` and
//                       `fullscreen off: content WxH`, or `fullscreen: not entered in 5 s`
//     close             `performClose`, as the close button does: the app ends when its last
//                       window closes, so the transcript is written first and the last line,
//                       `close: the app terminates`, comes from the app's willTerminate
//                       notification; still running 5 s later is a failed step
//     windows           the windows in mount order (MS-W2), as the Linux test host prints them:
//                       `windows N`, then `window I "TITLE"` with the words `main`, `key`,
//                       `closable`, `edited`, `hidden`; the frame and the tab group of each go to
//                       stderr. Two windows on the screen at one top-left fail the step (the
//                       `system` position cascades), and so do two windows of one template element
//                       in different tab groups
//     close-window [I]  the close button of the main window, or of window I (`performClose`);
//                       the transcript has what the host does (`close: event`, `close: ask
//                       "..."`, `close: the window closes`, `close: the app ends`)
//     quit              Mod+Q (Spec.swift `quitStep`), each step of the quit on a `quit:` line
//
// `close-window` and `quit` are steps of the Linux test host too, so they print a `=` line.

import AppKit
import BoinkEngine

extension StepRun {
    static let windowVerbs: Set<String> = ["keyloop", "resize", "fullscreen", "close", "windows"]
    static let maxKeyLoop = 64

    /// Run `w` if it is a window step; false for any other verb.
    func windowStep(_ w: [String]) throws -> Bool {
        switch w[0] {
        case "keyloop":
            if w.count != 1 { throw Stop.bad }
            keyLoop()
        case "resize":
            guard w.count == 3, let width = Int(w[1]), let height = Int(w[2]), width > 0, height > 0 else { throw Stop.bad }
            try resize(width, height)
        case "fullscreen":
            if w.count != 1 { throw Stop.bad }
            fullScreen()
        case "close":
            if w.count != 1 { throw Stop.bad }
            try closeWindow()
        case "windows":
            if w.count != 1 { throw Stop.bad }
            try listWindows()
        case "close-window":
            guard w.count <= 2, let at = w.count == 2 ? Int(w[1]) : 0 else { throw Stop.bad }
            try closeWindow(at)
        case "quit":
            if w.count != 1 { throw Stop.bad }
            try quitStep()
        default:
            return false
        }
        return true
    }

    /// The element a responder stands for: a field editor stands for its text field, a view
    /// for the nearest element view that holds it.
    func responderWord(_ r: NSResponder?) -> (word: String, key: ObjectIdentifier?) {
        guard let r else { return ("none", nil) }
        if r === host.window { return ("window", ObjectIdentifier(r)) }
        var view = r as? NSView
        if let editor = r as? NSTextView, editor.isFieldEditor, let owner = editor.delegate as? NSView { view = owner }
        var cursor = view
        while let v = cursor {
            if let n = host.byView[ObjectIdentifier(v)] {
                let label = text(n)
                return (label.isEmpty ? StepRun.tag(n) : "\(StepRun.tag(n)) \"\(label)\"", ObjectIdentifier(v))
            }
            cursor = v.superview
        }
        return ("?" + StepRun.className(r), ObjectIdentifier(view ?? r))
    }

    /// `keyloop`: the key view loop as Tab walks it.
    func keyLoop() {
        let window = host.window
        fputs("boink-macos: keyloop: full keyboard access \(NSApp.isFullKeyboardAccessEnabled), autorecalculates the key view loop \(window.autorecalculatesKeyViewLoop), initial first responder \(StepRun.className(window.initialFirstResponder)), its next valid key view \(StepRun.className((window.initialFirstResponder)?.nextValidKeyView))\n", __stderrp)
        _ = window.makeFirstResponder(nil)
        var words: [String] = []
        var seen = Set<ObjectIdentifier>()
        var closed = false
        for _ in 0..<StepRun.maxKeyLoop {
            window.selectNextKeyView(nil)
            let (word, key) = responderWord(window.firstResponder)
            guard let key, word != "window" else { break }
            if !seen.insert(key).inserted {
                closed = true
                break
            }
            words.append(word)
        }
        _ = window.makeFirstResponder(nil)
        if words.isEmpty {
            out.line("keyloop empty")
        } else {
            out.line("keyloop " + words.joined(separator: " > ") + (closed ? "" : " (not closed after \(StepRun.maxKeyLoop))"))
        }
    }

    /// `resize W H`.
    func resize(_ width: Int, _ height: Int) throws {
        let window = host.window
        window.setContentSize(NSSize(width: CGFloat(width), height: CGFloat(height)))
        window.contentView?.layoutSubtreeIfNeeded()
        window.display()
        let content = StepRun.sizeWord(window.contentView?.bounds.size)
        let page = StepRun.sizeWord(host.page.frame.size)
        out.line("resize \(width) \(height): content \(content), page \(page)")
        let want = "\(width)x\(height)"
        if content != want || page != want {
            out.line("FAIL: resize \(width) \(height): the content is \(content) and the page \(page), not \(want)")
            throw Stop.failed
        }
    }

    /// Take and send the app's events until `done` holds, at most `seconds`; whether it held.
    /// `RunLoop.run` would dequeue no event: the steps run inside applicationDidFinishLaunching,
    /// before NSApp's own event loop, and the window server's activation is an event.
    func waitFor(_ seconds: Double, _ done: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !done(), Date() < deadline {
            if let event = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.05), inMode: .default, dequeue: true) {
                NSApp.sendEvent(event)
            }
        }
        return done()
    }

    /// `fullscreen`: into full screen and back.
    func fullScreen() {
        let window = host.window
        try? makeKeyWindow()
        fputs("boink-macos: fullscreen: collection behavior \(window.collectionBehavior.rawValue), style mask \(window.styleMask.rawValue)\n", __stderrp)
        // The style mask changes when a transition starts; a toggle before it ends is ignored.
        let ended = FullScreenEnds(window)
        window.toggleFullScreen(nil)
        guard waitFor(5, { ended.entered }) else {
            out.line("fullscreen: not entered in 5 s")
            return
        }
        out.line("fullscreen on: content \(StepRun.sizeWord(window.contentView?.bounds.size))")
        window.toggleFullScreen(nil)
        guard waitFor(5, { ended.left }) else {
            out.line("fullscreen: not left in 5 s")
            return
        }
        out.line("fullscreen off: content \(StepRun.sizeWord(window.contentView?.bounds.size))")
    }

    /// `close`: the close button's action; the app must end.
    func closeWindow() throws {
        let transcript = out
        _ = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { _ in
            transcript.line("close: the app terminates")
            transcript.flush()
        }
        out.line("close: performClose")
        // The app may end inside the run loop below: what the steps wrote is out first.
        out.flush()
        host.window.performClose(nil)
        _ = waitFor(5) { false }
        out.line("FAIL: close: the app still runs 5 s after performClose (window visible \(host.window.isVisible))")
        throw Stop.failed
    }
}

extension StepRun {
    /// `windows`: the windows in mount order, and the checks of their places and tab groups.
    func listWindows() throws {
        let all = host.windowPages
        let key = host.keyPage
        out.line("windows \(all.count)")
        for (i, page) in all.enumerated() {
            var words = ""
            if i == 0 { words += " main" }
            if page === key { words += " key" }
            if page.window.styleMask.contains(.closable) { words += " closable" }
            if page.window.isDocumentEdited { words += " edited" }
            if !page.window.isVisible { words += " hidden" }
            out.put("  window \(i) ")
            // The implicit window has the `<boink:title>` text, as on the Linux test host.
            out.quoted(page.node == nil ? host.titles.last { $0.alive }?.text ?? "" : page.window.title)
            out.line(words)
            let f = page.window.frame
            fputs("boink-macos: window \(i): frame \(Int(f.minX)) \(Int(f.maxY)) \(Int(f.width))x\(Int(f.height)), tab group \(page.window.tabbingIdentifier)\n", __stderrp)
        }
        let shown = all.filter { $0.window.isVisible && $0.node != nil }
        for (i, a) in shown.enumerated() {
            for b in shown[(i + 1)...] {
                if a.window.frame.origin.x == b.window.frame.origin.x && a.window.frame.maxY == b.window.frame.maxY {
                    out.line("FAIL: windows: \"\(a.window.title)\" and \"\(b.window.title)\" open at one top-left")
                    throw Stop.failed
                }
                if a.node?.tabGroup == b.node?.tabGroup && a.window.tabbingIdentifier != b.window.tabbingIdentifier {
                    out.line("FAIL: windows: \"\(a.window.title)\" and \"\(b.window.title)\" are of one element and not in one tab group")
                    throw Stop.failed
                }
            }
        }
    }

    /// `close-window I`: the close button of window I (`performClose`, Windows.swift
    /// `closeAsked`), with the action of engine/lifecycle.zig as the Linux test host prints it.
    func closeWindow(_ at: Int) throws {
        let all = host.windowPages
        guard at >= 0, at < all.count else {
            out.line("FAIL: close-window \(at): \(all.count) windows are open")
            throw Stop.failed
        }
        let page = all[at]
        guard page.window.styleMask.contains(.closable) else {
            out.line("FAIL: close-window \(at): the window has no close button")
            throw Stop.failed
        }
        if host.holdsLostText(page.window) || host.holdsModal(page.window) {
            out.line("close: held by a sheet")
            return
        }
        let flags = host.windowFlags(page, main: page === host.main)
        switch boink_engine_close_action(flags, boink_engine_leave_guards()) {
        case UInt32(BOINK_CLOSE_EVENT):
            out.line("close: event")
        case UInt32(BOINK_CLOSE_ASK):
            out.line("close: ask \"\(DiscardQuestion.message)\"")
        default:
            if all.count == 1 && host.keepsRunning() {
                out.line("close: the window closes")
                break
            }
            // The app ends inside the close: what the steps wrote is out first.
            out.line("close: the app ends")
            out.flush()
        }
        page.window.performClose(nil)
        host.drain()
    }

    /// Log each window's first responder (with `changed`, only when it differs from the last
    /// one logged), for a focus that goes with no step asking for it.
    func noteResponders(_ when: String, changed: Bool = false) {
        let words = host.windowPages.map { "\(StepRun.className($0.window.firstResponder))\($0.window.isKeyWindow ? " (key)" : "")" }.joined(separator: ", ")
        if changed && words == loggedResponders { return }
        loggedResponders = words
        fputs("boink-macos: \(when): first responders \(words)\n", __stderrp)
    }
}

/// The ends of a window's full screen transitions.
final class FullScreenEnds {
    var entered = false
    var left = false
    private var tokens: [NSObjectProtocol] = []

    init(_ window: NSWindow) {
        let center = NotificationCenter.default
        tokens.append(center.addObserver(forName: NSWindow.didEnterFullScreenNotification, object: window, queue: nil) { [unowned self] _ in self.entered = true })
        tokens.append(center.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: nil) { [unowned self] _ in self.left = true })
    }

    deinit { tokens.forEach(NotificationCenter.default.removeObserver) }
}
