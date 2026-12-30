// From roc-native-macos 0039172ee21a3c4ba0ce8ea326a69dbc15502186, UPL 1.0 (see platforms/macos/LICENSE-UPL)
// The standard menu bar: the App, File, Edit, View, Go, Window and Help menus, which every
// app has. An item with a nil target sends its action down the responder chain, and AppKit
// enables it when something there takes the action: the focused text field for the Edit
// menu, the key window for Close, Minimize, Zoom and full screen, the app delegate for Go
// (`validateMenuItem`, Router.swift).
//
// Taken from upstream host/app/Menus.swift (`buildStandardBar` and its helpers) and changed:
// no Find, sidebar, inspector, toolbar or development items, no key dispatch of the host's
// own (AppKit's main menu takes the keys), and the Go menu of the router.

import AppKit

enum Menus {
    /// Marks the items the host made. AppKit adds items of its own to the bar (Emoji &
    /// Symbols, the window list), which differ between macOS versions.
    static let hostItem = NSUserInterfaceItemIdentifier("boink")

    static var appName: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String) ?? ProcessInfo.processInfo.processName
    }

    static func installStandardBar(delegate: AppDelegate) {
        let bar = NSMenu()
        let application = addMenu(to: bar, title: appName)
        add(to: application, "About \(appName)", #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
        application.addItem(.separator())
        let services = addMenu(to: application, title: "Services")
        application.addItem(.separator())
        add(to: application, "Hide \(appName)", #selector(NSApplication.hide(_:)), "h")
        add(to: application, "Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
        add(to: application, "Show All", #selector(NSApplication.unhideAllApplications(_:)))
        application.addItem(.separator())
        add(to: application, "Quit \(appName)", #selector(NSApplication.terminate(_:)), "q")

        let file = addMenu(to: bar, title: "File")
        add(to: file, "Close Window", #selector(NSWindow.performClose(_:)), "w")

        bar.addItem(editMenuItem())

        let view = addMenu(to: bar, title: "View")
        add(to: view, "Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])

        bar.addItem(delegate.goMenuItem())

        let window = addMenu(to: bar, title: "Window")
        add(to: window, "Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")
        add(to: window, "Zoom", #selector(NSWindow.performZoom(_:)))
        window.addItem(.separator())
        add(to: window, "Bring All to Front", #selector(NSApplication.arrangeInFront(_:)))

        let help = addMenu(to: bar, title: "Help")

        // Before AppKit gets the menus and adds its items.
        markHostItems(bar)
        NSApp.mainMenu = bar
        NSApp.servicesMenu = services
        NSApp.windowsMenu = window
        NSApp.helpMenu = help
    }

    private static func editMenuItem() -> NSMenuItem {
        let edit = NSMenu(title: "Edit")
        add(to: edit, "Undo", Selector(("undo:")), "z")
        add(to: edit, "Redo", Selector(("redo:")), "z", [.command, .shift])
        edit.addItem(.separator())
        add(to: edit, "Cut", #selector(NSText.cut(_:)), "x")
        add(to: edit, "Copy", #selector(NSText.copy(_:)), "c")
        add(to: edit, "Paste", #selector(NSText.paste(_:)), "v")
        add(to: edit, "Delete", #selector(NSText.delete(_:)))
        add(to: edit, "Select All", #selector(NSText.selectAll(_:)), "a")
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
                            _ modifiers: NSEvent.ModifierFlags = .command) {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
    }

    private static func markHostItems(_ menu: NSMenu) {
        for item in menu.items {
            item.identifier = hostItem
            if let submenu = item.submenu { markHostItems(submenu) }
        }
    }
}
