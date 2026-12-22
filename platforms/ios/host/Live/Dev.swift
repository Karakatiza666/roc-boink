// Dev mode of the live iOS app (`boink dev --host=ios`, docs/MOBILE_DEV_DESIGN.md 3.3): boink writes the files of the state directory
// in the app's data container and starts the app with BOINK_DEV_STATE and BOINK_DEV_BUILD (`SIMCTL_CHILD_`). The engine reads them.
// The app polls the engine each 50 ms between turns: 1 applies the batch of a markup swap (level 2), 2 saves the model (level 3) and
// ends the app. The build error of `dev-error` shows in a banner. The Kotlin twin is platforms/android/host Dev.kt and DevPoll.kt.
import Foundation
import SwiftUI

@MainActor enum Dev {
    static let intervalMs = 50
    private static var timer: Timer?

    /// The environment has BOINK_DEV_STATE: a run of `boink dev` (the engine turns dev mode on only in a dev build).
    static var asked: Bool { ProcessInfo.processInfo.environment["BOINK_DEV_STATE"] != nil }

    /// After the engine started: the poll runs while the process lives, when dev mode is on.
    static func start(_ host: LiveHost) {
        guard boink_engine_dev_on() == 1, timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: Double(intervalMs) / 1000, repeats: true) { _ in
            MainActor.assumeIsolated { tick(host) }
        }
    }

    /// One poll, on the main thread, between turns.
    static func tick(_ host: LiveHost) {
        // The engine is in a turn: the next tick takes it.
        if host.inTurn { return }
        switch boink_engine_dev_poll() {
        case 2:
            timer?.invalidate()
            timer = nil
            Bytes.with([UInt8]()) { boink_engine_dev_save($0, $1) }
            UserDefaults.standard.synchronize()
            logLine("[host] dev: quit")
            exit(0)
        case 1:
            // The records of the new markup are in the op buffer: a turn applies them.
            host.call("dev-swap") { 1 }
        default:
            break
        }
        var n = 0
        let error = Bytes.text(boink_engine_dev_error(&n), n)
        if error != host.devError {
            // The line that shows on the terminal that the app has the report (scripts/dev-ios.sh mac).
            logLine(error.isEmpty ? "[host] dev: build error cleared" : "[host] dev: build error shown (\(n) bytes)")
            host.devError = error
        }
    }
}

/// The build error over the app: at the bottom, at most half of the window, monospaced, it scrolls and its text can be selected.
struct DevBanner: View {
    let text: String

    var body: some View {
        GeometryReader { g in
            VStack {
                Spacer(minLength: 0)
                ScrollView {
                    Text(verbatim: text)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.white)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
                .frame(maxHeight: g.size.height / 2)
                .fixedSize(horizontal: false, vertical: true)
                .background(Color(red: 0x7f / 255, green: 0x1d / 255, blue: 0x1d / 255))
            }
        }
        .accessibilityIdentifier("boink-dev-error")
    }
}
