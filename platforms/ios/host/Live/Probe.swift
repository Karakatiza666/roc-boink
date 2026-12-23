// The probe of the live app for the simulator job of .github/workflows/ios.yml. Without BOINK_IOS_PROBE it does nothing.
// BOINK_IOS_PROBE=N: the app presses its last button N times through the same path as a tap, then logs the texts of the tree.
// BOINK_IOS_PROBE=nav:STEP,STEP,...: each step 1.5 s after the one before, through the paths of the user, then two log lines: the
// state 100 ms after it (`soon`) and 1.1 s after it. Steps: `press LABEL` (a button of the top screen), `fill TEXT` (the first text
// field of the top screen), `back` (the Back of the bar), `close` (the X of a sheet or a cover), `tab K` (a tap on a tab), `link URL`
// (the system opens the URL: the app's own scheme comes back through onOpenURL), `alert LABEL` (an action of the alert of a dialog),
// `tree` (nothing is done; one more log line 1.1 s after it, the mirror tree of the views and texts).
import Foundation
import UIKit

@MainActor enum Probe {
    static func run(_ host: LiveHost) {
        guard let value = ProcessInfo.processInfo.environment["BOINK_IOS_PROBE"] else { return }
        if value.hasPrefix("nav:") {
            let steps = value.dropFirst(4).split(separator: ",").map(String.init)
            after(1.5) { nav(host, steps, 1) }
            return
        }
        guard let n = Int(value) else { return }
        // After the first frame: the scene is there and the first turn is applied.
        after(1) {
            let buttons = host.mirror.subtree(host.mirror.root).filter { $0.tag == "button" }
            logLine("[host] ios probe: \(buttons.count) buttons, \(n) presses of the last one")
            if let last = buttons.last { for _ in 0..<n { host.press(last.key) } }
            let texts = host.mirror.subtree(host.mirror.root).filter { $0.kind == Wire.textNode || $0.kind == Wire.holeText }.map { $0.name }
            logLine("[host] ios probe: texts " + texts.joined(separator: "|"))
        }
    }

    private static func after(_ s: Double, _ body: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + s) { MainActor.assumeIsolated { body() } }
    }

    private static func nav(_ host: LiveHost, _ steps: [String], _ k: Int) {
        guard k <= steps.count else {
            logLine("[host] ios nav done")
            return
        }
        let step = steps[k - 1]
        let word = step.split(separator: " ", maxSplits: 1).map(String.init)
        let arg = word.count > 1 ? word[1] : ""
        let shown = Navigation.stacks.first { $0.showing }
        let group = shown.map { $0.modals.last ?? $0.root }
        var did = true
        switch word.first ?? "" {
        case "press":
            if let b = top(host).flatMap({ s in host.mirror.subtree(s).first { $0.tag == "button" && label(host, $0) == arg } }) { host.press(b.key) } else { did = false }
        case "fill":
            if let f = top(host).flatMap({ s in host.mirror.subtree(s).first { $0.tag == "text-field" } }) { host.event(f.key, "input", arg) } else { did = false }
        case "back": if let group { group.userBack() } else { did = false }
        case "close": if let group { group.userClose() } else { did = false }
        case "tab": host.selectTab(Int(arg) ?? -1)
        case "link": if let u = URL(string: arg) { UIApplication.shared.open(u) } else { did = false }
        case "alert": did = Alerts.tap(arg)
        case "tree": break
        default: did = false
        }
        if !did { logLine("[host] ios nav \(k) \(step): not done") }
        after(0.1) { logLine("[host] ios nav soon \(k) \(step): leaving=\(leaving(host))") }
        after(1.1) {
            logLine("[host] ios nav \(k) \(step): \(state(host))")
            if step == "tree" { logLine("[host] ios tree \(k): \(tree(host, host.mirror.root))") }
        }
        after(1.5) { nav(host, steps, k + 1) }
    }

    /// The live screen on top (the screen whose controls take events), or the root with no stack.
    private static func top(_ host: LiveHost) -> Node? {
        let screens = host.mirror.subtree(host.mirror.root).filter { $0.tag == Screens.screenTag && !Screens.blocked(host.mirror, $0) }
        return screens.last ?? host.mirror.root
    }

    private static func label(_ host: LiveHost, _ n: Node) -> String {
        host.mirror.subtree(n).filter { $0.kind == Wire.textNode || $0.kind == Wire.holeText }.map(\.name).joined()
    }

    private static func leaving(_ host: LiveHost) -> Int {
        host.mirror.subtree(host.mirror.root).filter { $0.tag == Screens.screenTag && $0.leaving }.count
    }

    /// The elements and texts under `n`, as the `dump` step of the recording sink prints them, on one line.
    private static func tree(_ host: LiveHost, _ n: Node) -> String {
        if n.kind == Wire.textNode || n.kind == Wire.holeText { return "\"\(n.name)\"" }
        let kids = host.mirror.kids(n).filter { $0.kind <= Wire.holeText }.map { tree(host, $0) }
        return "(" + ([n.name] + kids).joined(separator: " ") + ")"
    }

    private static func state(_ host: LiveHost) -> String {
        var len = 0
        let url = Bytes.text(boink_engine_nav_url(&len), len)
        let shown = Navigation.stacks.first { $0.showing }
        let texts = top(host).map { s in host.mirror.subtree(s).filter { $0.kind == Wire.textNode || $0.kind == Wire.holeText }.map(\.name).joined() } ?? ""
        return "leaving=\(leaving(host)) back=\(host.backState) tab=\(Screens.selected(host.mirror)) stacks=\(Navigation.stacks.count) "
            + "\(shown?.describe ?? "no container") url=\(url) alert=\(Alerts.title ?? "-") texts=\(texts)"
    }
}
