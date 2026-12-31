// The `<toolbar>` element (design 0010 mac-shell 3.6): the NSToolbar of its window, the window
// it is in, else the main window. The toolbar and its children have no views: at the batch's
// end the host makes the items from the nodes and updates them in place, so a search field
// keeps its text and focus while the items around it change.
//
// Customization is off: AppKit moves the items that do not fit to its overflow menu. A menu of
// a `toolbar-menu` is read from its nodes each time it opens (Menus.swift `NodeMenu`).

import AppKit

/// A mounted `toolbar` element and its NSToolbar.
final class Toolbar: NSObject, NSToolbarDelegate {
    let node: Node
    let bar: NSToolbar
    /// The window it is on.
    weak var window: NSWindow?
    /// The items of the app's buttons, menus and search fields, by identifier, and each one's node.
    var items: [NSToolbarItem.Identifier: (node: Node, item: NSToolbarItem)] = [:]
    /// The identifiers in the order of the nodes.
    var wanted: [NSToolbarItem.Identifier] = []

    init(_ node: Node) {
        self.node = node
        bar = NSToolbar(identifier: "boink.toolbar.\(node.id ?? noHandle)")
        super.init()
        bar.delegate = self
        bar.allowsUserCustomization = false
    }

    /// The search field, if the toolbar has one.
    var search: NSSearchToolbarItem? { items.values.lazy.compactMap { $0.item as? NSSearchToolbarItem }.first }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        items[id]?.item
    }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { wanted }
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { wanted }
}

/// The toolbar search field takes Host as its delegate; NSSearchFieldDelegate has no required method.
extension Host: NSSearchFieldDelegate {}

extension Host {
    static let toolbarName = elementName("toolbar")
    static let toolbarButtonName = elementName("toolbar-button")
    static let toolbarMenuName = elementName("toolbar-menu")
    static let toolbarSearchName = elementName("toolbar-search")
    static let toolbarSpaceName = elementName("toolbar-space")
    static let toolbarToggleName = elementName("toolbar-toggle")

    /// The toolbar and its items have no views.
    static func isToolbarPart(_ n: Node) -> Bool {
        [toolbarName, toolbarButtonName, toolbarMenuName, toolbarSearchName, toolbarSpaceName, toolbarToggleName].contains(n.name ?? "")
    }

    func addToolbar(_ n: Node) { toolbars.append(Toolbar(n)) }

    /// The node `n` is removed: its toolbar goes from its window.
    func removeToolbar(_ n: Node) {
        guard let at = toolbars.firstIndex(where: { $0.node === n }) else { return }
        let toolbar = toolbars.remove(at: at)
        for (_, made) in toolbar.items { dropItem(made.item) }
        if toolbar.window?.toolbar === toolbar.bar { toolbar.window?.toolbar = nil }
    }

    /// The batch's end, after the windows: each toolbar is on its window with the items and
    /// values of its nodes, and the standard menus show Show Toolbar and Find... for them.
    func syncToolbars() {
        var owners: [NSWindow] = []
        for toolbar in toolbars {
            let target = (windowPage(of: toolbar.node) ?? main).window
            if owners.contains(where: { $0 === target }) { fatal("<toolbar>: a window has one toolbar; this window has two") }
            owners.append(target)
            let attrs = toolbar.node.attrs
            switch attrs["display"] ?? "standard" {
            case "standard": toolbar.bar.displayMode = .default
            case "icon-only": toolbar.bar.displayMode = .iconOnly
            case "icon-and-label": toolbar.bar.displayMode = .iconAndLabel
            case "label-only": toolbar.bar.displayMode = .labelOnly
            case let word: fatal("display \(word) is not standard, icon-only, icon-and-label or label-only")
            }
            switch attrs["style"] ?? "automatic" {
            case "automatic": target.toolbarStyle = .automatic
            case "unified": target.toolbarStyle = .unified
            case "unified-compact": target.toolbarStyle = .unifiedCompact
            case "expanded": target.toolbarStyle = .expanded
            case let word: fatal("style \(word) is not automatic, unified, unified-compact or expanded")
            }
            #if BOINK_TEST
            noteSearchFocus("the display mode or style of a toolbar")
            #endif
            if target.toolbar !== toolbar.bar {
                if toolbar.window?.toolbar === toolbar.bar { toolbar.window?.toolbar = nil }
                target.toolbar = toolbar.bar
                relayout = true
            }
            toolbar.window = target
            // After the bar is on its window: AppKit can refuse an item of its own (a toggle,
            // a tracking separator) in a bar that is on none.
            updateItems(toolbar)
            #if BOINK_TEST
            noteSearchFocus("the items of a toolbar")
            #endif
        }
        Menus.showToolbarItems(toolbar: !toolbars.isEmpty, find: toolbars.contains { $0.search != nil }, target: self)
    }

    /// Make the bar's items those of the toolbar node's children, changing only what differs.
    private func updateItems(_ toolbar: Toolbar) {
        var wanted: [NSToolbarItem.Identifier] = []
        var live = Set<NSToolbarItem.Identifier>()
        if toolbar.node.children.filter({ $0.name == Host.toolbarSearchName }).count > 1 { fatal("<toolbar>: a toolbar has at most one <toolbar-search>") }
        for child in toolbar.node.children where child.name != nil {
            switch child.name {
            case Host.toolbarSpaceName:
                switch child.attrs["kind"] ?? "fixed" {
                case "fixed": wanted.append(.space)
                case "flexible": wanted.append(.flexibleSpace)
                case "sidebar-edge": wanted.append(.sidebarTrackingSeparator)
                case "inspector-edge": wanted.append(.inspectorTrackingSeparator)
                case let word: fatal("kind \(word) is not fixed, flexible, sidebar-edge or inspector-edge")
                }
            case Host.toolbarToggleName:
                switch child.attrs["pane"] ?? "sidebar" {
                case "sidebar": wanted.append(.toggleSidebar)
                case "inspector": wanted.append(.toggleInspector)
                case let word: fatal("pane \(word) is not sidebar or inspector")
                }
            default:
                let key = child.attrs["key"] ?? "node\(child.id ?? noHandle)"
                let id = NSToolbarItem.Identifier("boink.\(key)")
                if !live.insert(id).inserted { fatal("<toolbar>: two items have the key \"\(key)\"") }
                wanted.append(id)
                if let made = toolbar.items[id], made.node !== child { drop(id, from: toolbar) }
                if toolbar.items[id] == nil { toolbar.items[id] = (child, makeItem(child, id)) }
                updateItem(toolbar.items[id]!.item, child)
            }
        }
        for id in Array(toolbar.items.keys) where !live.contains(id) { drop(id, from: toolbar) }
        toolbar.wanted = wanted
        for (k, id) in wanted.enumerated() {
            if k < toolbar.bar.items.count && toolbar.bar.items[k].itemIdentifier == id { continue }
            if let later = toolbar.bar.items.indices.first(where: { $0 > k && toolbar.bar.items[$0].itemIdentifier == id }) {
                toolbar.bar.removeItem(at: later)
            }
            // A refused item leaves the bar short, and an index past its end is an exception.
            toolbar.bar.insertItem(withItemIdentifier: id, at: min(k, toolbar.bar.items.count))
        }
        while toolbar.bar.items.count > wanted.count { toolbar.bar.removeItem(at: toolbar.bar.items.count - 1) }
    }

    private func drop(_ id: NSToolbarItem.Identifier, from toolbar: Toolbar) {
        guard let made = toolbar.items.removeValue(forKey: id) else { return }
        dropItem(made.item)
        if let at = toolbar.bar.items.firstIndex(where: { $0.itemIdentifier == id }) { toolbar.bar.removeItem(at: at) }
    }

    private func dropItem(_ item: NSToolbarItem) {
        if let search = item as? NSSearchToolbarItem { byView.removeValue(forKey: ObjectIdentifier(search.searchField)) }
    }

    private func makeItem(_ n: Node, _ id: NSToolbarItem.Identifier) -> NSToolbarItem {
        switch n.name {
        case Host.toolbarMenuName:
            let item = NSMenuToolbarItem(itemIdentifier: id)
            item.menu = NodeMenu(node: n, host: self)  // Menus.swift
            item.autovalidates = false
            return item
        case Host.toolbarSearchName:
            let item = NSSearchToolbarItem(itemIdentifier: id)
            let field = SearchField()
            field.sendsSearchStringImmediately = false
            field.sendsWholeSearchString = false
            field.delegate = self
            field.target = self
            field.action = #selector(searched(_:))  // Fields.swift
            byView[ObjectIdentifier(field)] = n
            item.searchField = field
            return item
        default:
            let item = NSToolbarItem(itemIdentifier: id)
            item.isBordered = true
            item.autovalidates = false
            item.target = self
            item.action = #selector(toolbarPressed(_:))
            return item
        }
    }

    private func updateItem(_ item: NSToolbarItem, _ n: Node) {
        let name = Host.accessibleName(n.attrs["aria-label"])
        if let search = item as? NSSearchToolbarItem {
            guard let field = search.searchField as? SearchField else { return }
            field.placeholderString = n.attrs["placeholder"]
            field.setAccessibilityLabel(name)
            item.label = name ?? "Search"
            // Only a value that differs, and not while an input method composes in the field.
            if let value = n.attrs["value"], field.stringValue != value, composition(of: n) == nil { field.stringValue = value }
            return
        }
        let label = item is NSMenuToolbarItem ? n.attrs["title"] ?? "" : n.textContent
        item.label = label
        item.paletteLabel = label
        item.toolTip = name ?? label
        let image = Host.menuIcon(n)
        image?.accessibilityDescription = name ?? label
        item.image = image
        item.isEnabled = n.attrs["enabled"] != "false" && !isBlocked(n)
    }

    /// The node of a toolbar button's item.
    func toolbarNode(of item: NSToolbarItem) -> Node? {
        for toolbar in toolbars {
            if let made = toolbar.items[item.itemIdentifier], made.item === item { return made.node }
        }
        return nil
    }

    @objc func toolbarPressed(_ sender: NSToolbarItem) {
        guard let n = toolbarNode(of: sender), !isBlocked(n) else { return }
        dispatch("click", at: n)
    }

    /// The toolbar search fields that edit now, each with its selection (`apply`).
    func editingSearches() -> [(Toolbar, NSSearchField, NSRange)] {
        toolbars.compactMap { toolbar in
            guard let field = toolbar.search?.searchField, let editor = field.currentEditor() else { return nil }
            return (toolbar, field, editor.selectedRange)
        }
    }

    #if BOINK_TEST
    /// Log `phase` of a batch once a watched search field no longer edits after it.
    func noteSearchFocus(_ phase: String) {
        for field in watchedSearches where field.currentEditor() == nil {
            fputs("boink-macos: search focus lost by \(phase): \(searchState(field))\n", __stderrp)
            watchedSearches.removeAll { $0 === field }
        }
    }

    private func searchState(_ field: NSSearchField) -> String {
        let window = field.window
        let responder = window?.firstResponder.map { String(describing: type(of: $0)) } ?? "none"
        let size = window?.contentView?.frame.size
        return "in window \(window != nil), key \(window?.isKeyWindow == true), first responder \(responder), editing \(field.currentEditor() != nil), hidden \(field.isHiddenOrHasHiddenAncestor), accepts \(field.acceptsFirstResponder), width \(Double(field.frame.width)), window width \(Double(size?.width ?? 0))"
    }
    #endif

    /// A batch moves no focus, as on the Linux test host: a search field of `typing` that
    /// stopped editing, with nothing else focused in its window, edits again.
    func keepSearchFocus(_ typing: [(Toolbar, NSSearchField, NSRange)]) {
        for (toolbar, field, selection) in typing where field.currentEditor() == nil {
            guard toolbars.contains(where: { $0 === toolbar }), let item = toolbar.search, item.searchField === field,
                  let window = toolbar.window, windowPages.contains(where: { $0.window === window }),
                  window.attachedSheet == nil, window.firstResponder === window else { continue }
            #if BOINK_TEST
            fputs("boink-macos: search focus restore: before: \(searchState(field))\n", __stderrp)
            #endif
            // As Edit > Find... (`findInToolbar`): the item can have its field collapsed.
            item.beginSearchInteraction()
            let taken = window.makeFirstResponder(field)
            if taken { field.currentEditor()?.selectedRange = selection }
            #if BOINK_TEST
            fputs("boink-macos: search focus restore: makeFirstResponder \(taken), after: \(searchState(field))\n", __stderrp)
            #endif
        }
    }

    /// The toolbar of the key window, when it has a search field.
    var keyToolbarSearch: (window: NSWindow, item: NSSearchToolbarItem)? {
        let window = keyPage.window
        guard let item = toolbars.first(where: { $0.window === window })?.search else { return nil }
        return (window, item)
    }

    /// Edit > Find...: show the toolbar and focus its search field.
    @objc func findInToolbar(_ sender: Any?) {
        guard let found = keyToolbarSearch else { return }
        found.window.toolbar?.isVisible = true
        found.item.beginSearchInteraction()
        found.window.makeFirstResponder(found.item.searchField)
    }
}
