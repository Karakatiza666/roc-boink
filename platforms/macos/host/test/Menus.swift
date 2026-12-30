// The menu bar step of the test build's step mode, which the Linux test host does not have
// (it has no menu). It prints its own lines and no `=` line:
//
//     menu-bar          the items the host made in NSApp.mainMenu, as a tree: `menu "TITLE"`
//                       for a submenu, `item "TITLE"` with its key (`shift+cmd+z`) and
//                       `enabled` or `disabled` as AppKit validates it now, and `separator`.
//                       An item whose action NSApp takes has no state: it follows the other
//                       apps of the Mac (Show All, Hide Others).

import AppKit

extension StepRun {
    static let menuVerbs: Set<String> = ["menu-bar"]

    /// Run `w` if it is a menu step; false for any other verb.
    func menuStep(_ w: [String]) throws -> Bool {
        if w[0] != "menu-bar" { return false }
        if w.count != 1 { throw Stop.bad }
        guard let bar = NSApp.mainMenu else { throw fail("menu-bar: the app has no main menu") }
        dumpMenu(bar, 0)
        return true
    }

    private func dumpMenu(_ menu: NSMenu, _ depth: Int) {
        menu.update()
        let indent = String(repeating: "  ", count: depth)
        for item in menu.items where item.identifier == Menus.hostItem {
            if item.isSeparatorItem {
                out.line("\(indent)separator")
            } else if let submenu = item.submenu {
                out.put("\(indent)menu ")
                out.quoted(submenu.title)
                out.put("\n")
                dumpMenu(submenu, depth + 1)
            } else {
                out.put("\(indent)item ")
                out.quoted(item.title)
                if !item.keyEquivalent.isEmpty { out.put(" \(StepRun.keyWord(of: item))") }
                let target = item.action.flatMap { NSApp.target(forAction: $0, to: item.target, from: item) } as AnyObject?
                if target !== NSApp { out.put(item.isEnabled ? " enabled" : " disabled") }
                out.put("\n")
            }
        }
    }

    /// The key of an item in the word order of `<shortcut>`: ctrl, option, shift, cmd.
    private static func keyWord(of item: NSMenuItem) -> String {
        let names: [(NSEvent.ModifierFlags, String)] = [(.function, "fn"), (.control, "ctrl"), (.option, "option"), (.shift, "shift"), (.command, "cmd")]
        let held = names.filter { item.keyEquivalentModifierMask.contains($0.0) }.map(\.1)
        return (held + [item.keyEquivalent]).joined(separator: "+")
    }
}
