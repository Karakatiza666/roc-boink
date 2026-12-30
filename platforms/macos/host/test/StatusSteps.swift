// The status item and Dock tile steps of the test build (StatusItems.swift).
//
// `status-item`, `status` and `dock` are the steps of the Linux test host
// (engine/linux_host.zig), here read from the NSStatusItems and the Dock tile:
//
//     status-item "KEY" "ITEM"...  an item of the menu of the status item KEY; with no item,
//                                  a press of one that has no menu
//     status                       the status items: key, icon, title and menu
//     dock                         the badge and progress of the Dock tile

import AppKit

extension StepRun {
    static let statusVerbs: Set<String> = ["status", "dock"]

    /// Run `w` if it is a status step; false for any other verb.
    func statusStep(_ w: [String]) throws -> Bool {
        switch w[0] {
        case "status-item":
            guard w.count > 1, w.dropFirst().allSatisfy(StepRun.isQuoted) else { throw Stop.bad }
            probe.reset()
            try chooseStatusItem(StepRun.unquoted(w[1]), w.dropFirst(2).map(StepRun.unquoted))
        case "status":
            guard w.count == 1 else { throw Stop.bad }
            for status in host.statusItems { printStatusItem(status) }
        case "dock":
            guard w.count == 1 else { throw Stop.bad }
            printDock()
        default:
            return false
        }
        return true
    }

    func chooseStatusItem(_ key: String, _ path: [String]) throws {
        guard let status = host.statusItems.first(where: { $0.key == key }) else { throw fail("no status item \"\(key)\"") }
        if path.isEmpty {
            if status.item.menu != nil { throw fail("the status item \"\(key)\" has a menu: name an item") }
            status.item.button?.performClick(nil)
            host.drain()
            return
        }
        guard let menu = status.item.menu as? NodeMenu else { throw fail("the status item \"\(key)\" has no menu") }
        menu.rebuild()
        try choose(try appMenuItem(menu, path))
    }

    private func printStatusItem(_ status: StatusItem) {
        out.put("status-item ")
        out.quoted(status.key)
        out.put(" icon ")
        out.quoted(status.node.attrs["icon"] ?? "")
        out.put(" title ")
        out.quoted(status.item.button?.title ?? "")
        guard let menu = status.item.menu as? NodeMenu else { return out.line(" button") }
        out.line(" menu")
        menu.rebuild()
        printStatusMenu(menu, 1)
    }

    private func printStatusMenu(_ menu: NSMenu, _ depth: Int) {
        menu.update()
        let indent = String(repeating: "  ", count: depth)
        for item in menu.items {
            if item.isSeparatorItem {
                out.line("\(indent)divider")
            } else if let submenu = item.submenu {
                out.put("\(indent)menu ")
                out.quoted(submenu.title)
                out.put("\n")
                printStatusMenu(submenu, depth + 1)
            } else {
                out.put("\(indent)item ")
                out.quoted(item.title)
                out.put(item.isEnabled ? " enabled" : " disabled")
                if item.state == .on { out.put(" checked") }
                out.put("\n")
            }
        }
    }

    private func printDock() {
        out.put("dock badge ")
        out.quoted(NSApp.dockTile.badgeLabel ?? "")
        var progress = "idle"
        if let view = NSApp.dockTile.contentView as? DockTileView {
            let bar = view.indicator
            progress = bar.isIndeterminate ? "indeterminate" : "determinate \(Int(bar.doubleValue)) \(Int(bar.maxValue))"
        }
        out.line(" progress \(progress)")
    }
}
