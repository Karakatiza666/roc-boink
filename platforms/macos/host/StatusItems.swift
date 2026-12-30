// From roc-native-macos 0039172ee21a3c4ba0ce8ea326a69dbc15502186, UPL 1.0 (see platforms/macos/LICENSE-UPL)
// The status items and the Dock tile (design 0010 mac-shell 3.11): the `status-item` and
// `dock-tile` elements have no view. At each batch's end the host makes an NSStatusItem of
// each mounted `status-item`, and writes the last mounted `dock-tile` to the Dock.
//
// A status item with menu items has their menu, read from its nodes each time it opens
// (Menus.swift `NodeMenu`); else a press sends `click`.
//
// Taken from upstream host/window/StatusItems.swift and host/window/DockTile.swift and
// changed: the items read their nodes, not a property mirror; icons are SF Symbols only;
// more than one Dock tile may be mounted (the last wins).

import AppKit

/// A mounted `status-item` element and its NSStatusItem.
final class StatusItem: NSObject {
    let node: Node
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private(set) var key = ""
    private weak var host: Host?
    /// The attribute values the NSStatusItem shows.
    private var shown: [String: String] = [:]

    init(_ node: Node, of host: Host) {
        self.node = node
        self.host = host
        super.init()
        guard let button = item.button else { fatal("macOS gave <status-item> no button") }
        button.imagePosition = .imageLeading
        // The title often counts, and the items beside it should stay where they are.
        button.font = .monospacedDigitSystemFont(ofSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular)
    }

    /// Show the node's attributes and its menu; only what differs from last time is set.
    func update() {
        guard let button = item.button, let host else { return }
        let wanted = node.attrs["key"] ?? "main"
        if wanted != key {
            key = wanted
            // macOS keeps the place that the person dragged the item to under this name.
            item.autosaveName = "boink.status.\(wanted)"
        }
        if changed("icon", node.attrs["icon"] ?? "") { button.image = Host.menuIcon(node) }
        // The menu bar has one line.
        let title = (node.attrs["title"] ?? "").components(separatedBy: .newlines).joined(separator: " ")
        if changed("title", title) { button.title = title }
        if changed("aria-label", node.attrs["aria-label"] ?? "") {
            let label = Host.accessibleName(node.attrs["aria-label"])
            button.toolTip = label
            button.setAccessibilityTitle(label)
        }
        if node.children.contains(where: { Host.isMenuElement($0) }) {
            if item.menu == nil { item.menu = NodeMenu(node: node, host: host) }
            (button.target, button.action) = (nil, nil)
        } else {
            item.menu = nil
            (button.target, button.action) = (self, #selector(press))
        }
    }

    private func changed(_ name: String, _ value: String) -> Bool {
        shown.updateValue(value, forKey: name) != value
    }

    func remove() { NSStatusBar.system.removeStatusItem(item) }

    @objc private func press() {
        guard let host, !host.isBlocked(node) else { return }
        host.post("click", at: node, text: "")
    }
}

/// The Dock icon's badge and progress bar, of the `dock-tile` mounted last.
final class DockTile {
    private var nodes: [Node] = []
    private var badge: String?
    private var progress = "idle"
    private var view: DockTileView?
    /// Draws the moving bar of an indeterminate progress: the Dock does not animate a view.
    private var redraw: Timer?

    func add(_ n: Node) { nodes.append(n) }
    func remove(_ n: Node) { nodes.removeAll { $0 === n } }

    /// The batch's end: write what differs to the Dock.
    func sync() {
        let attrs = nodes.last?.attrs ?? [:]
        let wantedBadge = attrs["badge"].flatMap { $0.isEmpty ? nil : $0 }
        let wantedProgress = attrs["progress"] ?? "idle"
        if wantedBadge != badge {
            badge = wantedBadge
            NSApp.dockTile.badgeLabel = wantedBadge
        }
        if wantedProgress != progress {
            progress = wantedProgress
            showProgress()
        }
    }

    private func showProgress() {
        let tile = NSApp.dockTile
        if progress != "indeterminate" {
            redraw?.invalidate()
            redraw = nil
        }
        if progress == "idle" {
            tile.contentView = nil
            view = nil
        } else {
            let content = view ?? DockTileView(icon: NSApp.applicationIconImage)
            content.update(progress)
            if view == nil { tile.contentView = content }
            view = content
            if progress == "indeterminate" && redraw == nil {
                let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
                    guard let view = self?.view else { return }
                    view.animate(!NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
                    NSApp.dockTile.display()
                }
                RunLoop.main.add(timer, forMode: .common)
                redraw = timer
            }
        }
        tile.display()
    }
}

/// The app's icon with a progress bar along its bottom.
final class DockTileView: NSView {
    let indicator = NSProgressIndicator()
    private var animating = false

    init(icon: NSImage?) {
        super.init(frame: NSRect(x: 0, y: 0, width: 128, height: 128))
        autoresizingMask = [.width, .height]
        let image = NSImageView(frame: bounds)
        image.autoresizingMask = [.width, .height]
        image.image = icon
        image.imageScaling = .scaleProportionallyUpOrDown
        addSubview(image)
        indicator.style = .bar
        indicator.frame = NSRect(x: 0, y: 0, width: bounds.width, height: 14)
        indicator.autoresizingMask = [.width]
        indicator.minValue = 0
        addSubview(indicator)
    }

    required init?(coder: NSCoder) { fatalError("DockTileView is made in code") }

    /// `indeterminate`, or `determinate COMPLETED TOTAL` (`Mac.dock_progress_word`).
    func update(_ word: String) {
        if word == "indeterminate" {
            indicator.isIndeterminate = true
            animate(!NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            return
        }
        let parts = word.split(separator: " ")
        guard parts.count == 3, parts[0] == "determinate", let completed = UInt64(parts[1]), let total = UInt64(parts[2]) else {
            fatal("progress \(word) is not idle, indeterminate or determinate COMPLETED TOTAL")
        }
        animate(false)
        indicator.isIndeterminate = false
        indicator.maxValue = Double(total)
        indicator.doubleValue = Double(completed)
    }

    func animate(_ active: Bool) {
        guard animating != active else { return }
        animating = active
        if active { indicator.startAnimation(nil) } else { indicator.stopAnimation(nil) }
    }
}

extension Host {
    static let statusItemName = elementName("status-item")
    static let dockTileName = elementName("dock-tile")

    func isInStatusItem(_ n: Node) -> Bool {
        var up = n.parent
        while let c = up {
            if c.name == Host.statusItemName { return true }
            up = c.parent
        }
        return false
    }

    func addStatusItem(_ n: Node) { statusItems.append(StatusItem(n, of: self)) }

    func removeStatusItem(_ n: Node) {
        guard let at = statusItems.firstIndex(where: { $0.node === n }) else { return }
        statusItems.remove(at: at).remove()
    }

    /// The batch's end: each item shows its node, and no two have one key.
    func syncStatusItems() {
        var keys = Set<String>()
        for status in statusItems {
            status.update()
            if !keys.insert(status.key).inserted { fatal("<status-item>: two items have the key \"\(status.key)\"") }
        }
    }
}
