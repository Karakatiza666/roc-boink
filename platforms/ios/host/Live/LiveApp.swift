// The live iOS app (docs/MOBILE_DEV_DESIGN.md 3.2): the Roc app archive, the engine and this host in one executable (scripts/ios.sh link).
// One scene: the root of the tree on the palette's surface, and the dev banner over it.
import SwiftUI
import UIKit

@main struct LiveApp: App {
    @Environment(\.scenePhase) private var phase
    private let host = LiveHost.shared

    init() {
        let host = LiveHost.shared
        Render.host = host
        // A run of `boink dev` starts the convention check too, as the debug APK does.
        host.start(check: Dev.asked)
        Dev.start(host)
        Probe.run(host)
        NotificationCenter.default.addObserver(forName: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { LiveHost.shared.reducedMotion() }
        }
    }

    var body: some Scene {
        WindowGroup {
            LiveRoot(host: host)
                // A link of the app's URL scheme, also the one that started the app: after the first turn (start comes first).
                .onOpenURL { host.link($0) }
        }
        .onChange(of: phase) { _, now in
            if now == .background { host.stop() } else if now == .active { host.resume() }
        }
    }
}

struct LiveRoot: View {
    let host: LiveHost
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack(alignment: .topLeading) {
            Style.token("surface", .standard, dark: scheme == .dark).ignoresSafeArea()
            if let page = host.page { ScreenView(node: page).onAppear { Alerts.start() } }
            if !host.devError.isEmpty { DevBanner(text: host.devError).ignoresSafeArea(edges: .bottom) }
        }
    }
}
