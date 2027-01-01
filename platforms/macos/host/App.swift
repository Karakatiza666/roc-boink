// From roc-native-macos 1b4142f6f5ceea9915662bfb3568bdb12b0230c9, UPL 1.0 (see platforms/macos/LICENSE-UPL)
// The application: one engine instance (A1) in the implicit window or in the app's `<window>`
// elements (Windows.swift), the standard menu bar (Menus.swift), the windows sized again
// when their screens change (A2), and a quit that asks the edited windows first (MS-L1) and
// then waits for the `on_quit: Finish` work (`FinishingWork`).
//
// Changed from upstream host/App.swift: no Reload (decision O6: no Command-R reload), no
// `ROC_APPEARANCE` (step M20), no spec run (step M3), no benchmark (step M17); the engine
// is the Zig adapter (`Host.start`, `Host.stop`); a test build runs a step list instead
// (`BOINK_STEPS`, test/Steps.swift); a dev build polls `boink dev`'s files (Dev.swift).

import AppKit
import BoinkEngine

/// App Transport Security refuses plain HTTP unless `Info.plist` has an exception for the host:
/// one line for each granted `http://` origin that has none, so the refusal is not a surprise.
private func logPlainHttpWithoutException() {
    var length = 0
    guard let start = boink_engine_granted_origins(&length), length > 0 else { return }
    let origins = String(decoding: UnsafeBufferPointer(start: start, count: length), as: UTF8.self)
    let ats = Bundle.main.object(forInfoDictionaryKey: "NSAppTransportSecurity") as? [String: Any] ?? [:]
    if ats["NSAllowsArbitraryLoads"] as? Bool == true { return }
    let domains = ats["NSExceptionDomains"] as? [String: Any] ?? [:]
    for origin in origins.split(separator: "\n") where origin.hasPrefix("http://") {
        guard let host = URL(string: String(origin))?.host else { continue }
        let exception = domains[host] as? [String: Any]
        if exception?["NSExceptionAllowsInsecureHTTPLoads"] as? Bool == true { continue }
        FileHandle.standardError.write(Data("[host] grants: \(origin) is plain HTTP and Info.plist has no App Transport Security exception for \(host): the system may refuse it\n".utf8))
    }
}

/// `boink bundle` writes `BoinkSandbox` for an app with `sandbox` in its Build.roc. macOS sets
/// `APP_SANDBOX_CONTAINER_ID` in a sandboxed process, so without it the signature lost the
/// sandbox (another `codesign` signed the bundle again), and the app must not run without it.
private func stopIfSandboxIsMissing() {
    guard Bundle.main.object(forInfoDictionaryKey: "BoinkSandbox") != nil,
        ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] == nil
    else { return }
    fatal("This app asks for the App Sandbox, but its signature does not have it. Sign it again with boink bundle.")
}

// MARK: - The application

/// False for a menu-bar-only app: `MacBundle.dock_icon(Bool.False)` makes `boink bundle`
/// write `LSUIElement`.
var hasDockIcon: Bool { Bundle.main.object(forInfoDictionaryKey: "LSUIElement") as? Bool != true }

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

    /// The window takes Paste only while a `<boink:paste>` listens (`paste`, Paste.swift), so
    /// the menu item is grey without one.
    override func responds(to selector: Selector!) -> Bool {
        if selector == #selector(paste(_:)) { return (NSApp.delegate as? AppDelegate)?.host?.pasteSubs.isEmpty == false }
        return super.responds(to: selector)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var host: Host?
    /// The route of a URL scheme link that came before the engine started (RT13: a launch by
    /// the link; AppKit may call `application(_:open:)` before `applicationDidFinishLaunching`).
    var launchRoute: String?

    /// Files that Finder or the Dock opens with the app, for `<boink:open>` (Paste.swift).
    private func openFiles(_ urls: [URL]) {
        keepOpenedURLs(urls)
        host?.drain()
        // AppKit sends no reopen for an open with files: with no window in sight and no
        // `<boink:open>` to hear them, `reopen` lets the app mount one.
        if !urls.isEmpty, let host, host.openSubs.isEmpty, !host.hasWindowInSight { host.reopen() }
    }

    /// A link of the app's URL scheme (`CFBundleURLTypes`): at the start it is the route the app
    /// opens at, while it runs a push of the host's own. macOS keeps one instance itself.
    func application(_ application: NSApplication, open urls: [URL]) {
        openFiles(urls.filter(\.isFileURL))
        for url in urls where !url.isFileURL {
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
        logPlainHttpWithoutException()
        // A dev build (`boink dev`) takes the frame of the build before it (Dev.swift). A
        // `<window>` the start mounted is shown already, and the implicit window is not.
        let placed = host.devStart()
        if host.pages.isEmpty {
            if !placed { window.center() }
            window.makeKeyAndOrderFront(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        // Sized again for the screen it is shown on.
        host.refit()
    }

    /// The screens changed: each window keeps within the room it now has (`Host.windowRoom`).
    /// After the change, between turns: AppKit may report it from inside a resize the host
    /// itself made. A window that moves to another screen is its page's (Host.swift).
    func applicationDidChangeScreenParameters(_ note: Notification) { DispatchQueue.main.async { self.host?.refit() } }

    /// The app stays with a hidden `<window>`, a status item or no Dock icon (`Host.keepsRunning`).
    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { host?.keepsRunning() != true }

    /// A click on the Dock icon, or a second open from Finder. True: AppKit still brings back
    /// a minimized window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // The implicit window that the user closed while a status item kept the app.
        if !flag, let host, host.pages.isEmpty { host.window.makeKeyAndOrderFront(nil) }
        host?.reopen()
        return true
    }

    /// Closing the window or quitting tears the engine down once.
    func applicationWillTerminate(_ note: Notification) { host?.stop() }
}

// The recovery sheet holds a quit (TextEditing.swift); then the edited windows and the leave
// guards ask first (Windows.swift `quitAsked`, engine/lifecycle.zig).
extension AppDelegate {
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let host else { return .terminateNow }
        if host.lostTextsKeepApp() { return .terminateCancel }
        return host.quitAsked()
    }
}

// MARK: - Finish on quit (design 0010 mac-services 3.11)

/// A quit that waits for the `on_quit: Finish` work (`boink_engine_quit_work`). It polls the
/// count, shows the alert "Finishing work" after 2 s, and calls `done` once: when the count
/// is 0, or at Quit Now.
final class FinishingWork: NSObject {
    private static let alertDelay: TimeInterval = 2
    private let started = Date()
    private var timer: Timer?
    private var alert: NSAlert?
    private var done: (() -> Void)?

    init(done: @escaping () -> Void) {
        self.done = done
        super.init()
        // `.common`: AppKit waits for the answer to `terminateLater` in the modal panel mode.
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.check() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func check() {
        if boink_engine_quit_work() == 0 {
            finish()
        } else if alert == nil, -started.timeIntervalSinceNow >= FinishingWork.alertDelay {
            showAlert()
        }
    }

    /// Modeless: the app and its windows go on while the work runs.
    private func showAlert() {
        let alert = NSAlert()
        alert.messageText = "Finishing work"
        alert.informativeText = "The app quits when the work is done."
        let button = alert.addButton(withTitle: "Quit Now")
        // A Return that the user types in the app must not quit it.
        button.keyEquivalent = ""
        button.target = self
        button.action = #selector(finish)
        alert.layout()
        (alert.window as? NSPanel)?.worksWhenModal = true
        alert.window.center()
        alert.window.makeKeyAndOrderFront(nil)
        self.alert = alert
    }

    @objc private func finish() {
        guard let done else { return }
        self.done = nil
        timer?.invalidate()
        alert?.window.orderOut(nil)
        done()
    }
}

@main
struct Main {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(hasDockIcon ? .regular : .accessory)
        stopIfSandboxIsMissing()
        let delegate = AppDelegate()
        installNotificationDelegate()
        Menus.installStandardBar(delegate: delegate)
        app.delegate = delegate
        app.run()
    }
}
