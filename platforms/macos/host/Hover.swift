// From roc-native-macos 1b4142f6f5ceea9915662bfb3568bdb12b0230c9, UPL 1.0 (see platforms/macos/LICENSE-UPL)
// Hover: `Ui.hover`'s enter and leave, from one window-level tracking area.
//
// No view gets a tracking area of its own. The window's content view owns
// one (`.mouseMoved`, `.activeAlways`, `.inVisibleRect`); each mouse move
// AppKit delivers is hit-tested once, from the deepest view under the pointer
// up to the nearest node, and up the node tree to collect the elements that
// listen for `hover`. Leave and enter go only to the elements that left or
// joined that chain, as a browser's `mouseleave`/`mouseenter` do, so a move
// costs the depth of the tree, not its size, and a move within one element
// costs no turn at all. The turns of one move share one layout pass.
//
// `ui-hover` has no view of its own: its one child's view stands in its
// place in the parent's layout (`shownView`), so wrapping an element adds a
// node to the tree but no view.

import AppKit

/// The content view of a window, a sheet or a popover: the one tracking area every hover in it
/// comes from.
final class ContentView: NSView {
    weak var host: Host?

    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { fatal("ContentView is not archived") }

    // A spec run is driven by its steps alone (`move`, `hover`, `leave`),
    // never by wherever the person's pointer happens to be.
    private var live: Bool { !Host.scripted }
    /// The window it is in, when that is one of the host's (MS-W2: each window, sheet and
    /// popover) and no sheet is over it.
    private var hosting: NSWindow? {
        guard let window, window.attachedSheet == nil, host?.hostsPointer(window) == true else { return nil }
        return window
    }

    override func mouseMoved(with event: NSEvent) { if live, let w = hosting { host?.pointer(at: event.locationInWindow, in: w, time: event.timestamp) } }
    override func mouseEntered(with event: NSEvent) { if live, let w = hosting { host?.pointer(at: event.locationInWindow, in: w, time: event.timestamp) } }
    override func mouseExited(with event: NSEvent) { if live && hosting != nil { host?.pointerLeft() } }
}

extension Host {
    static let scripted = driven

    /// The pointer is at `point`, in the coordinates of `window`, moved by an
    /// event at `time` (`systemUptime`; a driven move is now).
    func pointer(at point: NSPoint, in window: NSWindow, time: Double = Bench.now()) {
        bench?.moved(time)
        // The pointer is captured or locked: its moves go to one element, and no chain changes (Pointer.swift).
        if pointers.lock != nil || pointers.held.values.contains(where: { $0.capture != nil }) { return }
        guard let content = window.contentView, let frame = content.superview else { return }
        let hit = content.hitTest(frame.convert(point, from: nil))
        hover(chain(under: hit), time: time)
    }

    /// The pointer has left the window.
    func pointerLeft() { hover([], time: Bench.now()) }

    /// The elements listening for `hover` at or above the node whose view is
    /// at or above `view`, outermost first.
    func chain(under view: NSView?) -> [Node] {
        var cursor = view
        var node: Node?
        while let v = cursor, node == nil {
            node = byView[ObjectIdentifier(v)]
            cursor = v.superview
        }
        var chain: [Node] = []
        while let n = node {
            if n.listeners["hover"] != nil { chain.append(n) }
            node = n.parent
        }
        return chain.reversed()
    }

    /// Move the hover to `next`: leave what it no longer holds, innermost
    /// first, then enter what it newly holds, outermost first.
    func hover(_ next: [Node], time: Double) {
        var kept = 0
        while kept < hovered.count, kept < next.count, hovered[kept] === next[kept] { kept += 1 }
        if kept == hovered.count, kept == next.count { return }
        var events: [(UInt64, UInt32, [UInt8])] = []
        func event(_ n: Node, _ word: String) {
            guard let listener = n.listeners["hover"], let id = route(n) else { return }
            events.append((id, listener.handler, Array(word.utf8)))
        }
        var i = hovered.count
        while i > kept { i -= 1; event(hovered[i], "leave") }
        for j in kept..<next.count { event(next[j], "enter") }
        hovered = next
        if !events.isEmpty { bench?.eventTime = time }
        send(events, as: .hover)
    }

    /// The node whose view shows `n` in its parent: `n`, or for a viewless
    /// `ui-hover`, its element child's (`nil` without one).
    func shownNode(_ n: Node) -> Node? {
        // A window, the implicit `app` element and a popover are no view of a stack (Windows.swift,
        // Popovers.swift).
        if n.name == Host.windowName || n.name == Host.appName || n.name == Host.popoverName { return nil }
        if Host.isMenuElement(n) { return nil }
        // Nor is a dialog or a sheet (Dialogs.swift), or a toolbar (Toolbar.swift).
        // Nor is the Dock tile; a status item is a menu element.
        if Host.isModal(n) || Host.isToolbarPart(n) || n.name == Host.dockTileName { return nil }
        // Nor is a side pane of a `panes` (Panes.swift).
        if Host.isSidePane(n) { return nil }
        guard n.name == "ui-hover" else { return n }
        return n.children.lazy.filter { $0.name != nil }.compactMap(self.shownNode).first
    }

    func shownView(_ n: Node) -> NSView? { shownNode(n)?.view }

    /// The views of the element children of `n` that have one in its place.
    func childViews(_ n: Node) -> [NSView] {
        n.children.compactMap { $0.name == nil ? nil : shownView($0) }
    }
}
