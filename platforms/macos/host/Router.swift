// The router's host (RT6, docs/TEMPLATES_DESIGN.md 4.6) and what the app asks of the window
// after a turn: Back and Forward (Cmd+[, Cmd+], the Go menu, a two-finger swipe), the page's
// scroll position per history entry, the focus and the announcement after a route change, and
// the URL a `Router.load!` opens.
//
// The history itself is the engine adapter's (`engine/nav.zig`: the stack, the events on the
// port `boink.nav`); the host drives it with `boink_engine_nav_go` and reads what the app asked
// with `boink_engine_ask` after each turn (`settleAsks`).

import AppKit
import BoinkEngine

/// The page's scroll position at the start of the turn, and the positions kept per history entry.
final class RouterScroll {
    var atTurnStart = NSPoint.zero
    var saved: [Int: NSPoint] = [:]
}

extension Host {
    /// The index of the current history entry and how many there are (the Go menu's state).
    var navState: (at: Int, count: Int) {
        var at: UInt32 = 0, count: UInt32 = 0
        boink_engine_nav_state(&at, &count)
        return (Int(at), Int(count))
    }

    /// The host's own Back (`n` -1) or Forward (1): the history moves and the app hears a `pop`.
    func navGo(_ n: Int32) {
        if halted { return }
        turn(.event) { boink_engine_nav_go(n) }
        drain()
    }

    /// A two-finger swipe goes Back or Forward, as in Safari: `deltaX` is positive for Back.
    func listenForSwipes() {
        swipeMonitor = NSEvent.addLocalMonitorForEvents(matching: .swipe) { [weak self] event in
            guard let self, event.window === self.window, event.deltaX != 0 else { return event }
            self.navGo(event.deltaX > 0 ? -1 : 1)
            return nil
        }
    }

    /// What the app asked of the window in the turn that just ran (after its batch is applied).
    func settleAsks() {
        while true {
            var from: UInt32 = 0, to: UInt32 = 0, len = 0
            var text: UnsafePointer<UInt8>?
            let kind = boink_engine_ask(&from, &to, &text, &len)
            if kind == 0 { return }
            let words = text.map { String(decoding: UnsafeBufferPointer(start: $0, count: len), as: UTF8.self) } ?? ""
            switch kind {
            case 1, 2, 3: routeChanged(kind: Int(kind), from: Int(from), to: Int(to))
            default: if let url = URL(string: words) { NSWorkspace.shared.open(url) }
            }
        }
    }

    /// A history move (1 push, 2 replace, 3 pop) from entry `from` to entry `to`: the page's
    /// scroll position of the entry it left is kept, a pop restores the one of its entry and a
    /// push starts at the top (a replace keeps the place), the first key view takes the focus
    /// and VoiceOver hears the window's title.
    func routeChanged(kind: Int, from: Int, to: Int) {
        let clip = page.contentView
        if kind != 2 { scrolling.saved[from] = scrolling.atTurnStart }
        if kind != 2 {
            let at = kind == 3 ? (scrolling.saved[to] ?? .zero) : .zero
            clip.scroll(to: at)
            page.reflectScrolledClipView(clip)
        }
        focusFirstKeyView()
        NSAccessibility.post(
            element: window, notification: .announcementRequested,
            userInfo: [.announcement: window.title, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }
}

/// The Go menu: Back (Cmd+[) and Forward (Cmd+]), enabled from the host's own stack index.
extension AppDelegate: NSMenuItemValidation {
    func goMenuItem() -> NSMenuItem {
        let go = NSMenu(title: "Go")
        go.addItem(withTitle: "Back", action: #selector(goBack(_:)), keyEquivalent: "[")
        go.addItem(withTitle: "Forward", action: #selector(goForward(_:)), keyEquivalent: "]")
        let item = NSMenuItem(title: "Go", action: nil, keyEquivalent: "")
        item.submenu = go
        return item
    }

    @objc func goBack(_ sender: Any?) { host?.navGo(-1) }
    @objc func goForward(_ sender: Any?) { host?.navGo(1) }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let state = host?.navState else { return false }
        switch item.action {
        case #selector(goBack(_:)): return state.at > 0
        case #selector(goForward(_:)): return state.at + 1 < state.count
        default: return true
        }
    }
}
