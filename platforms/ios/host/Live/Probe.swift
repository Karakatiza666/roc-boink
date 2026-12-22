// The probe of the live app for the simulator job of .github/workflows/ios.yml: with BOINK_IOS_PROBE=N in the environment, the app
// presses its last button N times through the same path as a tap, then logs the texts of the tree. Without the variable it does nothing.
import Foundation

@MainActor enum Probe {
    static func run(_ host: LiveHost) {
        guard let n = ProcessInfo.processInfo.environment["BOINK_IOS_PROBE"].flatMap({ Int($0) }) else { return }
        // After the first frame: the scene is there and the first turn is applied.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            MainActor.assumeIsolated {
                let buttons = host.mirror.subtree(host.mirror.root).filter { $0.tag == "button" }
                logLine("[host] ios probe: \(buttons.count) buttons, \(n) presses of the last one")
                if let last = buttons.last { for _ in 0..<n { host.press(last.key) } }
                let texts = host.mirror.subtree(host.mirror.root).filter { $0.kind == Wire.textNode || $0.kind == Wire.holeText }.map { $0.name }
                logLine("[host] ios probe: texts " + texts.joined(separator: "|"))
            }
        }
    }
}
