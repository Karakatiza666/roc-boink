// From roc-native-macos 1b4142f6f5ceea9915662bfb3568bdb12b0230c9, UPL 1.0 (see platforms/macos/LICENSE-UPL)
// The application: one window hosting one engine instance (A1), a menu with Quit, and
// the window sized again when its screen changes (A2).
//
// Changed from upstream host/App.swift: no Reload (decision O6: no Command-R reload), no
// `ROC_APPEARANCE` (step M20), no spec run (step M3), no benchmark (step M17); the engine
// is the Zig adapter (`Host.start`, `Host.stop`); a test build runs a step list instead
// (`BOINK_STEPS`, test/Steps.swift); a dev build polls `boink dev`'s files (Dev.swift).

import AppKit
import BoinkEngine

// MARK: - The application

/// The app's window. AppKit keeps a window within its screen's visible area when it is
/// shown, so the size a window settles at would depend on the display a driven run is
/// on. In a driven run the window keeps the size the host gives it, within the room of
/// `SpecScreen`; otherwise it is constrained as any window is, and the host keeps it
/// within its screen (`Host.windowRoom`).
final class HostWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        driven ? frameRect : super.constrainFrameRect(frameRect, to: screen)
    }

    /// A key that no view takes makes no sound in an app with a game, which reads the keys itself.
    override func noResponder(for eventSelector: Selector) {
        if eventSelector == #selector(NSResponder.keyDown(with:)), boink_engine_frame_state() & 1 != 0 { return }
        super.noResponder(for: eventSelector)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var host: Host?
    /// The route of a URL scheme link that came before the engine started (RT13: a launch by
    /// the link; AppKit may call `application(_:open:)` before `applicationDidFinishLaunching`).
    var launchRoute: String?

    /// A link of the app's URL scheme (`CFBundleURLTypes`): at the start it is the route the app
    /// opens at, while it runs a push of the host's own. macOS keeps one instance itself.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            guard let route = Deeplink.route(url.absoluteString) else { continue }
            if let host { host.deepLink(route) } else { launchRoute = route }
        }
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        let window = HostWindow(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 200),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false)
        window.title = ProcessInfo.processInfo.processName
        #if BOINK_TEST
        // `BOINK_APPEARANCE=dark` forces the appearance of a test run (the Mac's setting
        // does not decide it).
        switch ProcessInfo.processInfo.environment["BOINK_APPEARANCE"] {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        // A run does not depend on the Mac's setting: light unless forced.
        default: NSApp.appearance = NSAppearance(named: .aqua)
        }
        #endif
        let host = Host(window: window)
        self.host = host
        #if BOINK_TEST
        if let steps = ProcessInfo.processInfo.environment["BOINK_STEPS"] {
            // As a script does, a step run never takes keyboard focus.
            window.center()
            window.orderFrontRegardless()
            exit(StepRun(host).run(steps))
        }
        #endif
        // The app's local store (Files.swift), then its arguments as its flags (`init!`'s
        // first argument). `--route=/path` is the route the app opens at (RT6): the flags then
        // are the path, the entry index 0 and the other arguments, each on a line of its own.
        loadStorage()
        var args = Array(CommandLine.arguments.dropFirst())
        var flags = args.joined(separator: " ")
        // A scheme URL (`--route=NAME://...`, or the link that launched the app) is mapped to its
        // route (Deeplink.swift, RT13); a path is the route as it is.
        var route: String? = launchRoute
        if let at = args.firstIndex(where: { $0.hasPrefix("--route=/") || ($0.hasPrefix("--route=") && $0.contains("://")) }) {
            let value = String(args.remove(at: at).dropFirst("--route=".count))
            route = value.hasPrefix("/") ? value : (Deeplink.route(value) ?? route)
        }
        if let route {
            flags = "\(route)\n0\n" + args.joined(separator: " ")
        }
        // A spec run has no parts, as on the Linux test host: its dumps are the same on both.
        if !driven { HostParts.give(host) }
        host.start(flags: flags, check: driven)
        // A dev build (`boink dev`) takes the frame of the build before it (Dev.swift).
        if !host.devStart() { window.center() }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        // Sized again for the screen it is shown on.
        host.refit()
        window.delegate = self
    }

    /// The window moved to another screen, or the screens changed: the window keeps
    /// within the room it now has (`Host.windowRoom`). After the change, between turns:
    /// AppKit may report it from inside a resize the host itself made.
    func windowDidChangeScreen(_ note: Notification) { DispatchQueue.main.async { self.host?.refit() } }
    func applicationDidChangeScreenParameters(_ note: Notification) { DispatchQueue.main.async { self.host?.refit() } }

    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }

    /// Closing the window or quitting tears the engine down once.
    func applicationWillTerminate(_ note: Notification) { host?.stop() }
}

/// The standard Edit menu. Each item has a nil target, so AppKit sends the action down the
/// responder chain and the focused text field or text view handles it.
private func editMenuItem() -> NSMenuItem {
    let edit = NSMenu(title: "Edit")
    edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
    let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
    redo.keyEquivalentModifierMask = [.command, .shift]
    edit.addItem(.separator())
    edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    let item = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
    item.submenu = edit
    return item
}

@main
struct Main {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let menu = NSMenu()
        let item = NSMenuItem()
        item.submenu = NSMenu()
        item.submenu?.addItem(withTitle: "Quit \(ProcessInfo.processInfo.processName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(item)
        menu.addItem(editMenuItem())
        let delegate = AppDelegate()
        // The Go menu of the router (Router.swift): Back and Forward, enabled from the history.
        menu.addItem(delegate.goMenuItem())
        app.mainMenu = menu
        app.delegate = delegate
        app.run()
    }
}
