// The probe of the live app for the simulator job of .github/workflows/ios.yml. Without BOINK_IOS_PROBE it does nothing.
// BOINK_IOS_PROBE=N: the app presses its last button N times through the same path as a tap, then logs the texts of the tree.
// BOINK_IOS_PROBE=nav:STEP,STEP,...: each step 1.5 s after the one before, through the paths of the user, then two log lines: the
// state 100 ms after it (`soon`) and 1.1 s after it. Steps: `press LABEL` (a button of the top screen), `fill TEXT` (the first text
// field of the top screen), `back` (the Back of the bar), `close` (the X of a sheet or a cover), `tab K` (a tap on a tab), `link URL`
// (the system opens the URL: the app's own scheme comes back through onOpenURL), `alert LABEL` (an action of the alert of a dialog),
// `tree` (nothing is done; one more log line 1.1 s after it, the mirror tree of the views and texts).
// `mark TEXT` (nothing is done), `until TEXT` (waits until the texts have it, at most 30 s), `gone TEXT` (until they do not have it,
// at most 90 s), `gate NAME` (waits for the file NAME in the folder BOINK_IOS_GATES, at most 300 s: the test takes its pictures and then
// makes it), `hide` (waits until the app was hidden and is active again).
// In an app with a game or a surface each step has one more line, `ios game`, and there are more steps: `finger N down|move|up|cancel ID [DX DY]` (a
// finger on the element with this id, DX and DY points from its corner or a part of its size as `40%`; tests/ios/fingers.m makes the
// touch), `sound` (what the device played since the last `sound`, from the same library), `key HID down|up`,
// `rotate landscape|portrait`, `rate N` (frames each second, 0 for all), `audio began|ended|reset` (what the system says about the
// session) and `focus N` (a move of `Controls.port`).
import Foundation
import UIKit

@MainActor enum Probe {
    nonisolated static let asked = ProcessInfo.processInfo.environment["BOINK_IOS_PROBE"] != nil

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
        // The steps wait while the app is hidden.
        if host.stopped { return after(1) { nav(host, steps, k) } }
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
        case "tree", "mark": break
        case "until", "gone", "gate":
            did = word[0] == "gate" ? FileManager.default.fileExists(atPath: gates + "/" + arg) : state(host).contains(arg) == (word[0] == "until")
            if !did, waits < ["until": 300, "gone": 900][word[0], default: 3000] {
                if waits == 0 { logLine("[host] ios nav soon \(k) \(step): waits") }
                waits += 1
                return after(0.1) { nav(host, steps, k) }
            }
            waits = 0
        case "hide":
            logLine("[host] ios nav soon \(k) hide: waits")
            hides = true
            return back { nav(host, steps, k + 1) }
        case "sound":
            guard let heard = systemSymbol("boink_test_sound").map({ unsafeBitCast($0, to: Heard.self) }) else { did = false; break }
            let frames = heard(1)
            logLine("[host] ios sound \(k): frames \(Int(frames)) peak \(heard(0)) empty \(Int(heard(2))) bytes \(Int(heard(3)))")
        case "finger", "key", "rotate", "rate", "audio", "focus": did = game(host, word[0], arg.split(separator: " ").map(String.init))
        default: did = false
        }
        if !did { logLine("[host] ios nav \(k) \(step): not done") }
        after(0.1) { logLine("[host] ios nav soon \(k) \(step): leaving=\(leaving(host))") }
        after(1.1) {
            logLine("[host] ios nav \(k) \(step): \(state(host))")
            if host.playing || !GpuSurfaceView.all.isEmpty { logLine("[host] ios game \(k) \(step): \(gameState(host))") }
            if step == "tree" { logLine("[host] ios tree \(k): \(tree(host, host.mirror.root))") }
        }
        after(1.5) { nav(host, steps, k + 1) }
    }

    private static let gates = ProcessInfo.processInfo.environment["BOINK_IOS_GATES"] ?? ""
    /// How often a step that waits has looked.
    private static var waits = 0

    /// The app was not hidden since the step `hide`.
    private static var hides = false

    /// Runs `body` 1.5 s after the app was hidden and is active again.
    private static func back(_ body: @escaping @MainActor () -> Void) {
        if hides { hides = !LiveHost.shared.stopped }
        if hides || LiveHost.shared.stopped { return after(0.05) { back(body) } }
        after(1.5, body)
    }

    private typealias Finger = @convention(c) (Int32, Int32, Double, Double) -> Int32
    private typealias Heard = @convention(c) (Int32) -> Double
    private static let phases = ["down": 0, "move": 1, "up": 2, "cancel": 3]

    private static func game(_ host: LiveHost, _ what: String, _ args: [String]) -> Bool {
        guard let first = args.first else { return false }
        switch what {
        case "finger":
            guard args.count >= 3, let id = Int32(first), let phase = phases[args[1]], let box = box(host, args[2]),
                let send = systemSymbol("boink_test_finger").map({ unsafeBitCast($0, to: Finger.self) })
            else { return false }
            func part(_ i: Int, _ size: CGFloat) -> Double {
                guard args.count > 4 else { return Double(size / 2) }
                return args[i].hasSuffix("%") ? (Double(args[i].dropLast()) ?? 0) / 100 * Double(size) : Double(args[i]) ?? 0
            }
            let dx = part(3, box.width), dy = part(4, box.height)
            return send(id, Int32(phase), Double(box.minX) + dx, Double(box.minY) + dy) == 1
        case "key":
            guard let code = Int(first), args.count > 1 else { return false }
            host.devices.key(code, args[1] == "down", CACurrentMediaTime())
        case "rotate":
            guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene else { return false }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: first == "landscape" ? .landscapeRight : .portrait)) { logLine("[host] ios rotate: \($0)") }
        case "rate":
            host.frames.slowRate = Float(first) ?? 0
        case "audio":
            // The names of AVFAudio, which only an app with sounds is linked with. A type of 1 is the start of an interruption.
            let name = first == "reset" ? "AVAudioSessionMediaServicesWereResetNotification" : "AVAudioSessionInterruptionNotification"
            let type: UInt = first == "began" ? 1 : 0
            NotificationCenter.default.post(name: Notification.Name(name), object: nil, userInfo: ["AVAudioSessionInterruptionTypeKey": type])
        default:
            host.devices.moveFocus(UInt32(first) ?? 0)
        }
        return true
    }

    /// The place in the window of a surface (by its name) or of an element with a mark (by its `id`).
    private static func box(_ host: LiveHost, _ id: String) -> CGRect? {
        let mark = Mark.all.allObjects.first { $0.isSeen && host.screen.nodes[$0.key]?.attrs["id"] == id }
        return (GpuSurfaceView.all[id] ?? mark).map { $0.convert($0.bounds, to: nil) }
    }

    private static func gameState(_ host: LiveHost) -> String {
        let surfaces = GpuSurfaceView.all.sorted { $0.key < $1.key }.map { name, view in
            let r = view.convert(view.bounds, to: nil), size = view.layer.bounds.size, n = view.pictures
            return "\(name) at \(Int(r.minX)),\(Int(r.minY)) \(Int(size.width))x\(Int(size.height)) taken \(n.taken) shown \(n.shown)"
        }
        let safe = UIApplication.shared.connectedScenes.lazy.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.safeAreaInsets ?? .zero
        return "frames=\(host.frames.refreshes) scale=\(Int(UIScreen.main.nativeScale)) safe=\(Int(safe.top)),\(Int(safe.left)),\(Int(safe.bottom)),\(Int(safe.right)) "
            + "ring=\(host.ring.flatMap { host.mirror.node($0.id) }.map { label(host, $0) } ?? "-") surfaces=[\(surfaces.joined(separator: "; "))]"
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
