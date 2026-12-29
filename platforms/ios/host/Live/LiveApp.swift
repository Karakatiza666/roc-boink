// The live iOS app (docs/MOBILE_DEV_DESIGN.md 3.2): the Roc app archive, the engine and this host in one executable (scripts/ios.sh link).
// One scene: the root of the tree on the palette's surface, and the dev banner over it.
import SwiftUI
import UIKit

@main struct LiveApp: App {
    @Environment(\.scenePhase) private var phase
    private let host = LiveHost.shared
    /// `ios.sh link --fullscreen`: no status bar and no home indicator. A `gpu-surface` at the edge of the safe area goes on to the
    /// edge of the window, and the rest of the page stays in the safe area.
    static let fullscreen = Bundle.main.object(forInfoDictionaryKey: "BoinkFullscreen") as? Bool ?? false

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
                // The edges of the screen belong to the game first: a second swipe is the one of the system.
                .defersSystemGestures(on: host.playing ? .all : [])
                .statusBarHidden(LiveApp.fullscreen)
                .persistentSystemOverlays(LiveApp.fullscreen ? .hidden : .automatic)
        }
        .onChange(of: phase) { _, now in
            if now == .background { host.stop() } else if now == .active { host.resume() }
        }
    }
}

struct LiveRoot: View {
    let host: LiveHost
    @Environment(\.colorScheme) private var scheme

    /// The palette of the root element, for the space around the page.
    private var palette: PaletteColors {
        guard case .palette(let entries)? = host.page?.prop("palette") else { return .standard }
        return PaletteColors.standard.merged(entries)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Style.token("surface", palette, dark: scheme == .dark).ignoresSafeArea()
            if let page = host.page { ScreenView(node: page).onAppear { Alerts.start() } }
            if !host.devError.isEmpty { DevBanner(text: host.devError).ignoresSafeArea(edges: .bottom) }
        }
    }
}
