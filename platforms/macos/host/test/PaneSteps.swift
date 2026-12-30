// The split and panes steps of the test build (Panes.swift). Not named test/Panes.swift: swiftc
// refuses two files with one name in a build.
//
// `split` and `panes` are the steps of the Linux test host (engine/linux_host.zig), here read
// from the NSSplitView of each split and the NSSplitViewController of each window:
//
//     split    each split in the tree's order: its axis, its divider and the size of its first
//              pane along the axis, measured (`auto` for a split without `first-size`, whose
//              size AppKit decides)
//     panes    each window with panes, in mount order: each side pane shown or collapsed
//
// `menu "View" "Hide Sidebar"` (Menus.swift) toggles a pane of the key window.

import AppKit

extension StepRun {
    static let panesVerbs: Set<String> = ["split", "panes"]

    /// Run `w` if it is a split or panes step; false for any other verb.
    func panesStep(_ w: [String]) throws -> Bool {
        switch w[0] {
        case "split":
            if w.count != 1 { throw Stop.bad }
            var splits: [Node] = []
            host.root.walk { if $0.name == Host.splitName { splits.append($0) } }
            for (k, n) in splits.enumerated() {
                guard let split = n.view as? SplitBox else { throw fail("the split has no view") }
                split.window?.contentView?.layoutSubtreeIfNeeded()
                let first = n.attrs["first-size"] == nil ? "auto" : String(Int(split.firstExtent.rounded()))
                out.line("split \(k) axis \(n.attrs["axis"] ?? "side-by-side") divider \(n.attrs["divider"] ?? "thin") first \(first)")
            }
        case "panes":
            if w.count != 1 { throw Stop.bad }
            for (k, page) in host.windowPages.enumerated() {
                guard let panes = host.panesList.first(where: { $0.page === page }) else { continue }
                var line = "panes window \(k)"
                for role in ["sidebar", "inspector"] {
                    guard let item = panes.side(role) else { continue }
                    line += " \(role) \(item.isCollapsed ? "collapsed" : "shown")"
                }
                out.line(line)
            }
        default:
            return false
        }
        return true
    }
}
