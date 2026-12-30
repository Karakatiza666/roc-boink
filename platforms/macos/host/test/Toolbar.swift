// The toolbar step of the test build (Toolbar.swift).
//
// `toolbar` is the step of the Linux test host (engine/linux_host.zig), here read from the
// NSToolbar of each window and its items. `click` on a `toolbar-button` goes through the item,
// as AppKit sends it, and `menu "Edit" "Find..."` (Menus.swift) focuses the search field.

import AppKit

extension StepRun {
    static let toolbarVerbs: Set<String> = ["toolbar"]

    /// Run `w` if it is a toolbar step; false for any other verb.
    func toolbarStep(_ w: [String]) throws -> Bool {
        if w[0] != "toolbar" { return false }
        if w.count != 1 { throw Stop.bad }
        for (k, page) in host.windowPages.enumerated() {
            guard let toolbar = host.toolbars.first(where: { $0.window === page.window }) else { continue }
            out.line("toolbar window \(k) style \(toolbar.node.attrs["style"] ?? "automatic") display \(toolbar.node.attrs["display"] ?? "standard")")
            for item in toolbar.bar.items { printItem(item, of: toolbar) }
        }
        return true
    }

    private func printItem(_ item: NSToolbarItem, of toolbar: Toolbar) {
        let state = item.isEnabled ? "enabled" : "disabled"
        switch item.itemIdentifier {
        case .space: out.line("  space fixed")
        case .flexibleSpace: out.line("  space flexible")
        case .sidebarTrackingSeparator: out.line("  space sidebar-edge")
        case .inspectorTrackingSeparator: out.line("  space inspector-edge")
        case .toggleSidebar: out.line("  toggle sidebar")
        case .toggleInspector: out.line("  toggle inspector")
        default:
            if let search = item as? NSSearchToolbarItem {
                let field = search.searchField
                out.put("  search ")
                out.quoted(field.placeholderString ?? "")
                out.put(" value ")
                out.quoted(field.stringValue)
                out.line(field.currentEditor() != nil ? " focused" : "")
            } else {
                out.put(item is NSMenuToolbarItem ? "  menu " : "  button ")
                out.quoted(item.label)
                out.line(" \(state)")
            }
        }
    }

    /// The item of the toolbar button `n`, pressed as AppKit presses it.
    func pressToolbarButton(_ n: Node) throws {
        let item = host.toolbars.lazy.flatMap { $0.items.values }.first { $0.node === n }?.item
        guard let item else { throw fail("\(StepRun.tag(n)) is on no toolbar") }
        if !item.isEnabled { throw fail("the toolbar button \"\(item.label)\" is disabled") }
        guard let action = item.action else { throw fail("the toolbar button \"\(item.label)\" has no action") }
        NSApp.sendAction(action, to: item.target, from: item)
        host.drain()
    }
}
