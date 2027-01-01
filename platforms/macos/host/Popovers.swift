// The `<popover>` element (design 0010 mac-shell 3.12): while it is mounted, an NSPopover
// points at the view of the element around it, with the popover's children as its content (a
// vertical stack). The element has no view in that element's stack.
//
// The model decides. Escape and a click outside send `close`, and the popover stays until the
// app unmounts it. AppKit asks `popoverShouldClose` for those, never for the host's `close()`.

import AppKit

/// A mounted `popover` element and its NSPopover.
final class Popover {
    let node: Node
    let popover = NSPopover()
    /// Where it was last shown.
    weak var anchor: NSView?
    var edge: NSRectEdge = .maxY

    init(_ node: Node) {
        self.node = node
    }
}

extension Host {
    static let popoverName = elementName("popover")

    /// The popover's content: a vertical stack, padded.
    func makePopoverStack() -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        return stack
    }

    /// A new `popover` node; it shows at the sync after its view is made.
    func addPopover(_ n: Node) {
        popovers.append(Popover(n))
    }

    /// The `popover` node `n` left the tree: its NSPopover closes.
    func removePopover(_ n: Node) {
        guard let at = popovers.firstIndex(where: { $0.node === n }) else { return }
        let gone = popovers.remove(at: at)
        gone.popover.delegate = nil
        gone.popover.close()
    }

    /// The batch's end, after the windows are laid out: size each popover to its content and
    /// show it. One whose window is not on the screen yet shows at a later sync.
    func syncPopovers(_ unsettled: inout [Box]) {
        for entry in popovers {
            guard let content = entry.node.view as? NSStackView else { continue }
            _ = layoutPass(entry.node, &unsettled)
            let anchor = popoverAnchor(entry.node)
            guard anchor.window?.isVisible == true else { continue }
            if entry.popover.contentViewController == nil { attach(content, to: entry.popover) }
            content.layoutSubtreeIfNeeded()
            entry.popover.contentSize = content.fittingSize
            let edge = Host.popoverEdge(entry.node.attrs["edge"], anchor)
            if entry.popover.isShown && entry.anchor === anchor && entry.edge == edge { continue }
            entry.anchor = anchor
            entry.edge = edge
            entry.popover.delegate = self
            entry.popover.behavior = .transient
            entry.popover.animates = !driven && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            entry.popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: edge)
        }
    }

    private func attach(_ content: NSStackView, to popover: NSPopover) {
        // Its own tracking area: hover in the popover (Hover.swift); the pointer monitor takes
        // the popover's window too (Pointer.swift `hostsPointer`).
        let container = ContentView()
        container.host = self
        content.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            content.topAnchor.constraint(equalTo: container.topAnchor),
            content.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        let controller = NSViewController()
        controller.view = container
        popover.contentViewController = controller
    }

    /// The view of the element around the popover (a `<window>`'s and a `<sheet>`'s is its root stack).
    private func popoverAnchor(_ n: Node) -> NSView {
        var cursor = n.parent
        while let c = cursor, c !== root {
            if let view = c.name == Host.windowName || Host.isModal(c) ? c.view : shownView(c) { return view }
            cursor = c.parent
        }
        fatal("<popover> has no element around it to point at")
    }

    /// `edge` as an edge of `anchor`'s own coordinates; `bottom` without it.
    private static func popoverEdge(_ word: String?, _ anchor: NSView) -> NSRectEdge {
        let rightToLeft = anchor.userInterfaceLayoutDirection == .rightToLeft
        switch word ?? "bottom" {
        case "top": return anchor.isFlipped ? .minY : .maxY
        case "bottom": return anchor.isFlipped ? .maxY : .minY
        case "leading": return rightToLeft ? .maxX : .minX
        case "trailing": return rightToLeft ? .minX : .maxX
        default: fatal("edge \(word ?? "") is not top, bottom, leading or trailing")
        }
    }

    /// Escape asks the last mounted popover that has `onclose` to close; true when one did. A
    /// popover behind a dialog or sheet, or in one that waits, is not asked.
    func closePopoverAsked() -> Bool {
        let open = popovers.last { entry in
            entry.node.view != nil && entry.node.listeners["close"] != nil && !isCovered(entry.node)
        }
        guard let entry = open else { return false }
        post("close", at: entry.node, text: "close")
        return true
    }

    /// Whether the popover `n` is behind a dialog or sheet, or in one that waits.
    private func isCovered(_ n: Node) -> Bool {
        isBlocked(n) || sequence(first: n, next: { $0.parent }).contains { isWaitingModal($0) }
    }
}

extension Host: NSPopoverDelegate {
    /// A click outside (or Escape in the popover): the app hears `close`, and the popover
    /// stays while it is mounted. A covered popover hears nothing: AppKit also asks for the
    /// Escape that closes the sheet in front of it.
    func popoverShouldClose(_ popover: NSPopover) -> Bool {
        if let n = popovers.first(where: { $0.popover === popover })?.node, n.listeners["close"] != nil, !isCovered(n) {
            post("close", at: n, text: "close")
        }
        return false
    }
}
