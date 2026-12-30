// The menu steps of the test build.
//
// `menu`, `context-menu`, `menu-button` and `expect-menu-item` are the steps of the Linux test
// host (engine/linux_host.zig), here through the NSMenu objects of Menus.swift:
//
//     menu "TITLE"... "ITEM"               choose an item of the menu bar
//     context-menu LOC "ITEM"...           choose an item of the context menu at LOC
//     menu-button LOC "ITEM"...            choose an item of the menu button LOC
//     expect-menu-item STATE "TITLE"... "ITEM"
//                                          STATE is enabled, disabled, checked or unchecked
//
// `menu-bar` is Mac only (the Linux test host has no standard menus). It prints its own lines
// and no `=` line:
//
//     menu-bar          the items the host made in NSApp.mainMenu, as a tree: `menu "TITLE"`
//                       for a submenu, `item "TITLE"` with its key (`shift+cmd+z`) and
//                       `enabled` or `disabled` as AppKit validates it now, `checked` for an
//                       item with a check mark, and `separator`. A hidden item is left out.
//                       An item whose action NSApp takes has no state: it follows the other
//                       apps of the Mac (Show All, Hide Others).

import AppKit

extension StepRun {
    static let menuVerbs: Set<String> = ["menu-bar"]

    /// Run `w` if it is a menu step; false for any other verb.
    @discardableResult
    func menuStep(_ w: [String]) throws -> Bool {
        switch w[0] {
        case "menu":
            probe.reset()
            try choose(try appMenuItem(try mainMenu(), try menuPath(w.dropFirst(), atLeast: 2)))
        case "expect-menu-item":
            guard w.count > 1 else { throw Stop.bad }
            let (_, item) = try appMenuItem(try mainMenu(), try menuPath(w.dropFirst(2), atLeast: 2))
            let got: String
            switch w[1] {
            case "enabled", "disabled": got = item.isEnabled ? "enabled" : "disabled"
            case "checked", "unchecked": got = item.state == .on ? "checked" : "unchecked"
            default: throw Stop.bad
            }
            if got != w[1] { throw fail("the item is \(got)") }
        case "context-menu", "menu-button":
            // The step mode's locator; the spec mode reads its own (Spec.swift).
            let (n, used) = try locate(w.dropFirst())
            try chooseMenu(w[0], at: n, Array(w.dropFirst(1 + used)))
        case "menu-bar":
            if w.count != 1 { throw Stop.bad }
            dumpMenu(try mainMenu(), 0)
        default:
            return false
        }
        return true
    }

    /// `context-menu` and `menu-button` at node `n`, with the quoted titles of the path.
    func chooseMenu(_ verb: String, at n: Node, _ words: [String]) throws {
        let path = try menuPath(words[...], atLeast: 1)
        if verb == "menu-button" && n.name == Host.toolbarMenuName {
            guard let menu = host.toolbars.lazy.flatMap({ $0.items.values }).first(where: { $0.node === n })?.item as? NSMenuToolbarItem, let nodeMenu = menu.menu as? NodeMenu else { throw fail("the toolbar menu is on no toolbar") }
            if !menu.isEnabled { throw fail("the menu button \"\(accessibleName(n))\" is disabled") }
            nodeMenu.rebuild()
            try choose(try appMenuItem(nodeMenu, path))
            return
        }
        if verb == "menu-button" {
            guard let button = n.view as? NSPopUpButton, let menu = button.menu as? NodeMenu else { throw fail("\(StepRun.tag(n)) is not a menu button") }
            if !button.isEnabled { throw fail("the menu button \"\(accessibleName(n))\" is disabled") }
            menu.rebuild()
            // The first item is the button's title.
            try choose(try appMenuItem(menu, path, skipping: 1))
            return
        }
        // The menu that a secondary click at the view opens: the nearest view up that has one.
        var view = n.control
        while let v = view, !(v.menu is NodeMenu) { view = v.superview }
        guard let menu = view?.menu as? NodeMenu else { throw fail("no context menu at \(StepRun.tag(n)) or above it") }
        menu.rebuild()
        try choose(try appMenuItem(menu, path))
    }

    private func mainMenu() throws -> NSMenu {
        guard let bar = NSApp.mainMenu else { throw fail("menu-bar: the app has no main menu") }
        return bar
    }

    private func menuPath(_ words: ArraySlice<String>, atLeast: Int) throws -> [String] {
        guard words.count >= atLeast, words.allSatisfy(StepRun.isQuoted) else { throw Stop.bad }
        return words.map(StepRun.unquoted)
    }

    /// The item at `path` (submenu titles, then the item's) in `menu`, with its menu, validated
    /// as AppKit validates it when the menu opens. `App` is the app menu, whose title is the
    /// app's name. `skipping` items of the first menu are not searched.
    private func appMenuItem(_ menu: NSMenu, _ path: [String], skipping: Int = 0) throws -> (NSMenu, NSMenuItem) {
        var menu = menu
        for (k, title) in path.enumerated() {
            menu.update()
            let isItem = k + 1 == path.count
            if k == 0 && !isItem && title == "App" && menu === NSApp.mainMenu, let app = menu.items.first?.submenu {
                menu = app
                continue
            }
            let found = menu.items.dropFirst(k == 0 ? skipping : 0).first {
                !$0.isHidden && (isItem ? $0.submenu == nil && $0.title == title : $0.submenu?.title == title)
            }
            guard let item = found else { throw fail("no \(isItem ? "item" : "submenu") \"\(title)\" in the menu") }
            if isItem { return (menu, item) }
            menu = item.submenu!
        }
        throw Stop.bad
    }

    private func choose(_ found: (menu: NSMenu, item: NSMenuItem)) throws {
        if !found.item.isEnabled { throw fail("the menu item \"\(found.item.title)\" is disabled") }
        found.menu.performActionForItem(at: found.menu.index(of: found.item))
        host.drain()
    }

    private func dumpMenu(_ menu: NSMenu, _ depth: Int) {
        menu.update()
        let indent = String(repeating: "  ", count: depth)
        for item in menu.items where item.identifier == Menus.hostItem && !item.isHidden {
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
                if item.state == .on { out.put(" checked") }
                out.put("\n")
            }
        }
    }

    /// The key of an item in the word order of `<shortcut>`: ctrl, option, shift, cmd.
    private static func keyWord(of item: NSMenuItem) -> String {
        let names: [(NSEvent.ModifierFlags, String)] = [(.function, "fn"), (.control, "ctrl"), (.option, "option"), (.shift, "shift"), (.command, "cmd")]
        let held = names.filter { item.keyEquivalentModifierMask.contains($0.0) }.map(\.1)
        // A named key's character does not print: its word.
        let unprintable = item.keyEquivalent.unicodeScalars.allSatisfy { $0.value <= 0x20 || $0.value >= 0xf700 }
        let key = unprintable ? Menus.keyCharacters.first { $0.value == item.keyEquivalent }?.key : nil
        return (held + [key ?? item.keyEquivalent]).joined(separator: "+")
    }
}
