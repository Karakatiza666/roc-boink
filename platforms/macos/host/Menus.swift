// From roc-native-macos 0039172ee21a3c4ba0ce8ea326a69dbc15502186, UPL 1.0 (see platforms/macos/LICENSE-UPL)
// The menus: the standard menu bar, the menus of the app's `menu-bar` elements in it, context
// menus and menu buttons (design 0010 mac-shell 3.4, 3.5).
//
// The menu elements have no view (but `menu-button`): the host makes the NSMenu objects from
// their nodes. The bar is made again after a batch that changed a `menu-bar`; a context menu and
// a button's menu read their nodes each time they open.
//
// The standard menu bar has the App, File, Edit, View, Go, Window and Help menus, which every
// app has. An item with a nil target sends its action down the responder chain, and AppKit
// enables it when something there takes the action: the focused text field for the Edit
// menu, the key window for Close, Minimize, Zoom and full screen, the app delegate for Go
// (`validateMenuItem`, Router.swift).
//
// Taken from upstream host/app/Menus.swift (`buildStandardBar` and its helpers) and changed:
// Show Toolbar, Find..., Show Sidebar and Show Inspector come and go with the toolbars and
// panes, no development items, no key dispatch of the host's
// own (AppKit's main menu takes the keys), the Go menu of the router, and the menus of the
// app's elements.

import AppKit

enum Menus {
    /// Marks the items the host made. AppKit adds items of its own to the bar (Emoji &
    /// Symbols, the window list), which differ between macOS versions.
    static let hostItem = NSUserInterfaceItemIdentifier("boink")

    static var appName: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String) ?? ProcessInfo.processInfo.processName
    }

    /// The standard menus that take the items of a `<menu slot>`, by the slot's word.
    private(set) static var slots: [String: NSMenu] = [:]
    /// The items of the standard bar by the `standard` word of `<menu-item>`.
    private(set) static var standards: [String: NSMenuItem] = [:]
    /// The `standard` commands that a focused text field takes itself.
    static let editStandards: Set<String> = ["undo", "redo", "cut", "copy", "paste", "delete", "select-all"]
    /// The items that the app's `menu-bar` elements added, each with its menu, and the standard
    /// items that they hide.
    private static var added: [(menu: NSMenu, item: NSMenuItem)] = []
    private static var hidden: [NSMenuItem] = []
    /// Whether an item that the app added to the bar has a key.
    private(set) static var barHasKeys = false
    /// How many items of the app were chosen.
    static var chosen = 0

    static func installStandardBar(delegate: AppDelegate) {
        let bar = NSMenu()
        let application = addMenu(to: bar, title: appName)
        add(to: application, "About \(appName)", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), standard: "about")
        application.addItem(.separator())
        let services = addMenu(to: application, title: "Services")
        application.addItem(.separator())
        add(to: application, "Hide \(appName)", #selector(NSApplication.hide(_:)), "h", standard: "hide")
        add(to: application, "Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option], standard: "hide-others")
        add(to: application, "Show All", #selector(NSApplication.unhideAllApplications(_:)), standard: "show-all")
        application.addItem(.separator())
        add(to: application, "Quit \(appName)", #selector(NSApplication.terminate(_:)), "q", standard: "quit")

        let file = addMenu(to: bar, title: "File")
        add(to: file, "Close Window", #selector(NSWindow.performClose(_:)), "w", standard: "close")

        bar.addItem(editMenuItem())

        let view = addMenu(to: bar, title: "View")
        add(to: view, "Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control], standard: "full-screen")

        bar.addItem(delegate.goMenuItem())

        let window = addMenu(to: bar, title: "Window")
        add(to: window, "Minimize", #selector(NSWindow.performMiniaturize(_:)), "m", standard: "minimize")
        add(to: window, "Zoom", #selector(NSWindow.performZoom(_:)), standard: "zoom")
        window.addItem(.separator())
        add(to: window, "Bring All to Front", #selector(NSApplication.arrangeInFront(_:)), standard: "bring-all-to-front")

        let help = addMenu(to: bar, title: "Help")

        slots["app"] = application
        slots["file"] = file
        slots["view"] = view
        slots["window"] = window
        slots["help"] = help

        // Before AppKit gets the menus and adds its items.
        markHostItems(bar)
        NSApp.mainMenu = bar
        NSApp.servicesMenu = services
        NSApp.windowsMenu = window
        NSApp.helpMenu = help
    }

    /// View > Show Toolbar is in the bar while the app has a toolbar, and Edit > Find...
    /// while a toolbar has a search field.
    static func showToolbarItems(toolbar: Bool, find: Bool, target: Host) {
        show("show-toolbar", toolbar, in: "view", before: "full-screen") {
            let item = NSMenuItem(title: "Show Toolbar", action: #selector(NSWindow.toggleToolbarShown(_:)), keyEquivalent: "t")
            item.keyEquivalentModifierMask = [.command, .option]
            return item
        }
        show("find", find, in: "edit", before: nil) {
            let item = NSMenuItem(title: "Find...", action: #selector(Host.findInToolbar(_:)), keyEquivalent: "f")
            item.target = target
            return item
        }
    }

    /// View > Show Sidebar and Show Inspector are in the bar while a window has that pane
    /// (Panes.swift): each is titled Show or Hide by the key window's pane when the menu opens.
    static func showPaneItems(sidebar: Bool, inspector: Bool, target: Host) {
        show("show-sidebar", sidebar, in: "view", before: "full-screen") {
            let item = NSMenuItem(title: "Show Sidebar", action: #selector(Host.toggleSidebarPane(_:)), keyEquivalent: "s")
            item.keyEquivalentModifierMask = [.control, .command]
            item.target = target
            return item
        }
        show("show-inspector", inspector, in: "view", before: "full-screen") {
            let item = NSMenuItem(title: "Show Inspector", action: #selector(Host.toggleInspectorPane(_:)), keyEquivalent: "i")
            item.keyEquivalentModifierMask = [.control, .command]
            item.target = target
            return item
        }
    }

    /// Insert the item of `word` before the standard item `before` (nil: after Select All), or
    /// take it out.
    private static func show(_ word: String, _ wanted: Bool, in slot: String, before: String?, make: () -> NSMenuItem) {
        guard let menu = slots[slot] else { return }
        if let item = standards[word] {
            if wanted { return }
            menu.removeItem(item)
            standards[word] = nil
        } else if wanted {
            let item = make()
            item.identifier = hostItem
            let next = before.flatMap { standards[$0] }.map { menu.index(of: $0) }
            let after = standards["select-all"].map { menu.index(of: $0) + 1 }
            menu.insertItem(item, at: next ?? after ?? menu.items.count)
            standards[word] = item
        }
    }

    /// Take out the items that the app added, and show the standard items that they hid.
    static func removeAppItems() {
        for (menu, item) in added where menu.index(of: item) >= 0 { menu.removeItem(item) }
        added = []
        for item in hidden { item.isHidden = false }
        hidden = []
        barHasKeys = false
    }

    /// Hide the standard item `word` while an app item of the bar answers its command.
    static func hideStandard(_ word: String) {
        guard let item = standards[word] else { return }
        item.isHidden = true
        hidden.append(item)
    }

    /// Put the items of `items` (the app's menus of one slot) in their standard menu, at the
    /// place of the slot, with a separator between them and the host's items.
    static func insert(_ items: NSMenu, slot: String) {
        guard let menu = slots[slot], !items.items.isEmpty else { return }
        var at = menu.items.count
        var before = false, after = false
        switch slot {
        case "app": at = min(1, menu.items.count); before = true
        case "file", "view": at = 0; after = true
        case "edit": before = true
        case "window": at = (standards["zoom"].map { menu.index(of: $0) + 1 }) ?? at; before = true
        default: break
        }
        var moved = take(items)
        if before { moved.insert(.separator(), at: 0) }
        if after { moved.append(.separator()) }
        place(moved, in: menu, at: at)
    }

    /// Put the app's own menus (`<menu title>`) before the Window menu.
    static func insertMenus(_ menus: NSMenu) {
        guard let bar = NSApp.mainMenu, let window = slots["window"] else { return }
        let at = bar.items.firstIndex { $0.submenu === window } ?? bar.items.count
        place(take(menus), in: bar, at: at)
    }

    private static func take(_ menu: NSMenu) -> [NSMenuItem] {
        let items = menu.items
        menu.removeAllItems()
        return items
    }

    private static func place(_ items: [NSMenuItem], in menu: NSMenu, at: Int) {
        for (k, item) in items.enumerated() {
            item.identifier = hostItem
            if let submenu = item.submenu { markHostItems(submenu) }
            if hasKeys(item) { barHasKeys = true }
            menu.insertItem(item, at: at + k)
            added.append((menu, item))
        }
    }

    private static func hasKeys(_ item: NSMenuItem) -> Bool {
        !item.keyEquivalent.isEmpty || item.submenu?.items.contains(where: hasKeys) == true
    }

    /// The character of each key word of `Mac.Key` that is not a letter or a digit: its key
    /// equivalent in a menu.
    static let keyCharacters: [String: String] = {
        var table: [String: String] = [
            "return": "\r", "escape": "\u{1b}", "space": " ", "tab": "\t", "delete": "\u{8}",
            "forward-delete": "\u{f728}", "home": "\u{f729}", "end": "\u{f72b}", "page-up": "\u{f72c}",
            "page-down": "\u{f72d}", "up": "\u{f700}", "down": "\u{f701}", "left": "\u{f702}", "right": "\u{f703}",
            "minus": "-", "equal": "=", "comma": ",", "period": ".", "slash": "/", "semicolon": ";",
            "quote": "'", "backquote": "`", "backslash": "\\", "bracket-left": "[", "bracket-right": "]",
        ]
        // F1 is U+F704 (NSF1FunctionKey), and the others follow it.
        for k in 1...12 { table["f\(k)"] = String(Character(Unicode.Scalar(UInt32(0xf703 + k))!)) }
        return table
    }()

    /// The key equivalent and modifiers of a word in the grammar of Shortcuts.swift
    /// (`shift+cmd+k`).
    static func keyEquivalent(_ word: String) -> (key: String, modifiers: NSEvent.ModifierFlags) {
        var parts = word.split(separator: "+").map(String.init)
        guard let name = parts.popLast() else { fatal("keys: \(word) has no key") }
        var modifiers: NSEvent.ModifierFlags = []
        for part in parts {
            switch part {
            case "ctrl": modifiers.insert(.control)
            case "option": modifiers.insert(.option)
            case "shift": modifiers.insert(.shift)
            case "cmd": modifiers.insert(.command)
            default: fatal("keys: \(part) of \(word) is not a modifier")
            }
        }
        return (keyCharacters[name] ?? name, modifiers)
    }

    private static func editMenuItem() -> NSMenuItem {
        let edit = NSMenu(title: "Edit")
        add(to: edit, "Undo", Selector(("undo:")), "z", standard: "undo")
        add(to: edit, "Redo", Selector(("redo:")), "z", [.command, .shift], standard: "redo")
        edit.addItem(.separator())
        add(to: edit, "Cut", #selector(NSText.cut(_:)), "x", standard: "cut")
        add(to: edit, "Copy", #selector(NSText.copy(_:)), "c", standard: "copy")
        add(to: edit, "Paste", #selector(NSText.paste(_:)), "v", standard: "paste")
        add(to: edit, "Delete", #selector(NSText.delete(_:)), standard: "delete")
        add(to: edit, "Select All", #selector(NSText.selectAll(_:)), "a", standard: "select-all")
        slots["edit"] = edit
        return submenuItem(edit)
    }

    private static func submenuItem(_ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    private static func addMenu(to parent: NSMenu, title: String) -> NSMenu {
        let menu = NSMenu(title: title)
        parent.addItem(submenuItem(menu))
        return menu
    }

    private static func add(to menu: NSMenu, _ title: String, _ action: Selector, _ key: String = "",
                            _ modifiers: NSEvent.ModifierFlags = .command, standard: String) {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        standards[standard] = item
    }

    private static func markHostItems(_ menu: NSMenu) {
        for item in menu.items {
            item.identifier = hostItem
            if let submenu = item.submenu { markHostItems(submenu) }
        }
    }
}

/// The menu of a `context-menu`, a `menu-button` or a `status-item` element, read from its nodes each time it
/// opens. A button's menu has the button's title as its first item (a pull-down button shows it).
final class NodeMenu: NSMenu, NSMenuDelegate {
    let node: Node
    weak var host: Host?

    init(node: Node, host: Host) {
        self.node = node
        self.host = host
        super.init(title: "")
        delegate = self
        rebuild()
    }

    required init(coder: NSCoder) { fatalError("NodeMenu is made in code") }

    func menuNeedsUpdate(_ menu: NSMenu) { rebuild() }

    func rebuild() {
        removeAllItems()
        if node.name == Host.menuButtonName {
            let hidden = node.attrs["title-display"] == "hidden"
            let title = NSMenuItem(title: hidden ? "" : node.attrs["title"] ?? "", action: nil, keyEquivalent: "")
            title.image = Host.menuIcon(node)
            addItem(title)
        }
        host?.fillMenu(self, from: node, inBar: false)
    }
}

extension Host {
    static let menuBarName = elementName("menu-bar")
    static let menuName = elementName("menu")
    static let menuItemName = elementName("menu-item")
    static let contextMenuName = elementName("context-menu")
    static let menuButtonName = elementName("menu-button")
    static let dividerName = elementName("divider")

    /// The elements that hold menu items: their items are no text of the view around them.
    static func holdsMenu(_ n: Node) -> Bool {
        n.name == menuBarName || n.name == menuName || n.name == contextMenuName || n.name == menuButtonName
            || n.name == toolbarMenuName || n.name == statusItemName
    }

    /// The elements of a menu, which have no view. A `menu-button` has one.
    static func isMenuElement(_ n: Node) -> Bool {
        if n.name == dividerName { return n.parent.map(holdsMenu) == true }
        return n.name == menuItemName || (holdsMenu(n) && n.name != menuButtonName)
    }

    /// The title of a `menu`: its `title`, else the name of the standard menu of its `slot`.
    static func menuTitle(_ n: Node) -> String {
        if let title = n.attrs["title"] { return title }
        return n.attrs["slot"].map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? ""
    }

    /// The SF Symbol of the `icon` attribute (`symbol:NAME`, `NAME` or `none`).
    static func menuIcon(_ n: Node) -> NSImage? {
        guard let icon = n.attrs["icon"], icon != "none" else { return nil }
        let symbol = icon.hasPrefix("symbol:") ? String(icon.dropFirst("symbol:".count)) : icon
        return NSImage(systemSymbolName: symbol, accessibilityDescription: symbol)
    }

    /// The NSMenuItem of the `menu-item` node `n`. Only an item of the bar has a key: its
    /// `keys`, else the key of its standard command.
    private func menuItem(_ n: Node, inBar: Bool) -> NSMenuItem {
        let item = NSMenuItem(title: n.textContent, action: #selector(chooseMenuItem(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = n
        item.state = n.attrs["checked"].map { $0 != "false" } == true ? .on : .off
        item.image = Host.menuIcon(n)
        if let label = Host.accessibleName(n.attrs["aria-label"]) { item.setAccessibilityLabel(label) }
        guard inBar else { return item }
        let standard = n.attrs["standard"]
        if let keys = n.attrs["keys"] {
            (item.keyEquivalent, item.keyEquivalentModifierMask) = Menus.keyEquivalent(keys)
        } else if let standard, let twin = Menus.standards[standard] {
            item.keyEquivalent = twin.keyEquivalent
            item.keyEquivalentModifierMask = twin.keyEquivalentModifierMask
        } else if standard == "settings" {
            (item.keyEquivalent, item.keyEquivalentModifierMask) = Menus.keyEquivalent("cmd+comma")
        }
        if let standard { Menus.hideStandard(standard) }
        return item
    }

    /// Append the menu items, dividers and submenus of `n`'s children to `menu`. Submenus
    /// with one title are one submenu.
    func fillMenu(_ menu: NSMenu, from n: Node, inBar: Bool) {
        for child in n.children {
            if child.name == Host.menuItemName {
                menu.addItem(menuItem(child, inBar: inBar))
            } else if child.name == Host.dividerName {
                menu.addItem(.separator())
            } else if child.name == Host.menuName {
                fillSubmenu(of: menu, from: child, inBar: inBar)
            }
        }
    }

    private func fillSubmenu(of menu: NSMenu, from n: Node, inBar: Bool) {
        let title = Host.menuTitle(n)
        if let same = menu.items.compactMap(\.submenu).first(where: { $0.title == title }) {
            fillMenu(same, from: n, inBar: inBar)
            return
        }
        let submenu = NSMenu(title: title)
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        menu.addItem(item)
        fillMenu(submenu, from: n, inBar: inBar)
    }

    /// The `menu-bar` nodes of the tree, in its order.
    private func menuBars() -> [Node] {
        var found: [Node] = []
        func visit(_ n: Node) {
            if n.name == Host.menuBarName { found.append(n); return }
            for child in n.children { visit(child) }
        }
        visit(root)
        return found
    }

    /// A `menu-bar` inside a `<window>` counts only while that window is the key window
    /// (Windows.swift `keyPage`, which a driven run keeps without the focus).
    private func barCounts(_ bar: Node) -> Bool {
        var up = bar.parent
        while let n = up {
            if n.name == Host.windowName { return page(of: n).map { $0 === keyPage } ?? false }
            up = n.parent
        }
        return true
    }

    /// Put the menus of the mounted `menu-bar` elements in the standard bar again.
    func syncMenuBar() {
        menusDirty = false
        Menus.removeAppItems()
        var slotted: [String: NSMenu] = [:]
        let own = NSMenu()
        for bar in menuBars() where barCounts(bar) {
            for menu in bar.children where menu.name == Host.menuName {
                if let slot = menu.attrs["slot"] {
                    let items = slotted[slot] ?? NSMenu()
                    slotted[slot] = items
                    fillMenu(items, from: menu, inBar: true)
                } else {
                    fillSubmenu(of: own, from: menu, inBar: true)
                }
            }
        }
        for slot in ["app", "file", "edit", "view", "window", "help"] {
            if let items = slotted[slot] { Menus.insert(items, slot: slot) }
        }
        Menus.insertMenus(own)
    }

    /// Note that `n` changed: when it is in a `menu-bar`, the bar is made again after the batch.
    func menusTouched(_ n: Node) {
        if menusDirty { return }
        var up: Node? = n
        while let c = up {
            if c.name == Host.menuBarName { menusDirty = true; return }
            up = c.parent
        }
    }

    /// Give `owner`'s view, and the view of each `hover` in it, the menu of its `context-menu`
    /// child. An editable text field keeps the system's text menu, a pop-up button its choices.
    func attachContextMenus(_ owner: Node) {
        attachContextMenu(owner)
        for child in owner.children where child.name == Host.hoverName { attachContextMenu(child) }
    }

    private func attachContextMenu(_ element: Node) {
        guard var view = shownNode(element)?.control else { return }
        if let list = view as? ListBox { view = list.table }
        if let outline = view as? OutlineBox { view = outline.table }
        if view is NSPopUpButton || (view as? NSTextField)?.isEditable == true || element.name == Host.elementName("text-area") { return }
        if let menu = element.children.first(where: { $0.name == Host.contextMenuName }) {
            if (view.menu as? NodeMenu)?.node !== menu { view.menu = NodeMenu(node: menu, host: self) }
        } else if view.menu is NodeMenu {
            view.menu = nil
        }
    }

    /// A menu item is grey when it is not `enabled`, or has no `onclick` and no standard command,
    /// or, but for the edit commands, while a dialog or sheet is in front of it.
    func menuItemEnabled(_ n: Node) -> Bool {
        if isBlocked(n) && !Menus.editStandards.contains(n.attrs["standard"] ?? "") { return false }
        return n.attrs["enabled"] != "false" && (n.listeners["click"] != nil || n.attrs["standard"] != nil)
    }

    /// The user chose an item of the app. A focused text field takes its own edit commands;
    /// else the app's `onclick` runs, or, with none, the standard command.
    @objc func chooseMenuItem(_ sender: NSMenuItem) {
        guard let n = sender.representedObject as? Node else { return }
        Menus.chosen += 1
        let standard = n.attrs["standard"]
        let action = standard.flatMap { Menus.standards[$0]?.action }
        let editing = ((NSApp.keyWindow ?? window).firstResponder as? NSText)?.isEditable == true
        if let action, editing, Menus.editStandards.contains(standard ?? "") {
            NSApp.sendAction(action, to: nil, from: sender)
        } else if let listener = n.listeners["click"], let block = route(n) {
            windowShown = false
            send(block, listener.handler, [])
            // A choice in the menu bar's status area leaves the app in the background: a window
            // that the app then showed comes in front of the other apps.
            if windowShown && isInStatusItem(n) && !driven { NSApp.activate() }
        } else if let action {
            NSApp.sendAction(action, to: nil, from: sender)
        }
    }
}

extension Host: NSMenuItemValidation {
    /// The host is also the target of the items of its pop-up buttons, which have no node.
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(findInToolbar(_:)) { return keyToolbarSearch != nil }
        if let shown = validatePaneItem(item) { return shown }
        guard let n = item.representedObject as? Node else { return true }
        return menuItemEnabled(n)
    }
}
