// The parts of this host for the files, sounds, saves, text and gamepads of an app
// (`boink_engine_host` of boink_engine.h), and the life of the app for its sounds and saves.
// `libboink_media.dylib` and `libboink_gpu.dylib` are loaded by the engine, for an app that has them in
// its bundle (scripts/macos.sh `bundle`).

import AppKit
import BoinkEngine

enum HostParts {
    /// The host of the calls that come from the engine.
    fileprivate(set) static weak var host: Host?

    /// `~/Library/Application Support/<app>/saves`; `$BOINK_SAVES_DIR` is another folder. The engine
    /// makes it at the first write.
    static var saves: String? {
        if let dir = ProcessInfo.processInfo.environment["BOINK_SAVES_DIR"], !dir.isEmpty { return dir }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        return base?.appendingPathComponent(Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName).appendingPathComponent("saves").path
    }

    /// Before the start of the engine. `change` is for the step mode.
    static func give(_ host: Host, change: (inout boink_host_parts, inout boink_text) -> Void = { _, _ in }) {
        HostParts.host = host
        let assets = Array((Assets.directory ?? "").utf8), saves = Array((HostParts.saves ?? "").utf8)
        var text = TextEngine.table
        var parts = boink_host_parts()
        parts.flags = UInt32(BOINK_HOST_PADS)
        parts.rumble = { pad, device, low, high, ms in
            // Pad 4 is the motor of a phone.
            if pad < 4 { HostParts.host?.devices.pads.rumble(device, low: low, high: high, ms: ms) }
        }
        parts.focus = { action in
            // The engine can be inside a turn.
            DispatchQueue.main.async { if let host = HostParts.host, !host.stopped { host.moveFocus(action) } }
        }
        change(&parts, &text)
        assets.withUnsafeBufferPointer { a in
            saves.withUnsafeBufferPointer { s in
                withUnsafePointer(to: text) { t in
                    if !assets.isEmpty { (parts.assets, parts.assets_len) = (a.baseAddress, a.count) }
                    if !saves.isEmpty { (parts.saves, parts.saves_len) = (s.baseAddress, s.count) }
                    parts.text = t
                    boink_engine_host(&parts)
                }
            }
        }
    }
}

/// Tells the engine when the app is hidden and shown. A window that another one covers is still shown:
/// its music goes on.
final class AppLife {
    private var observers: [NSObjectProtocol] = []
    private var shown = true
    private weak var window: NSWindow?

    init(_ window: NSWindow) {
        self.window = window
        let center = NotificationCenter.default
        for (name, object) in [
            (NSApplication.didHideNotification, nil), (NSApplication.didUnhideNotification, nil),
            (NSWindow.didMiniaturizeNotification, window), (NSWindow.didDeminiaturizeNotification, window),
        ] as [(Notification.Name, NSWindow?)] {
            observers.append(center.addObserver(forName: name, object: object, queue: nil) { [weak self] _ in self?.changed() })
        }
    }

    private func changed() {
        let now = !NSApp.isHidden && !(window?.isMiniaturized ?? false)
        if now == shown { return }
        shown = now
        _ = boink_engine_app(UInt32(now ? BOINK_APP_SHOWN : BOINK_APP_HIDDEN), 0)
    }

    /// The app ends: its saves go to the disk, for at most 2 seconds.
    func stop() {
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers = []
        _ = boink_engine_app(UInt32(BOINK_APP_FLUSH), 2000)
    }
}
