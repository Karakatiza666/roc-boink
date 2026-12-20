import QuartzCore
import SwiftUI
import UIKit

/// One line for each event: milliseconds since the start, then the words.
enum Log {
    static let env = ProcessInfo.processInfo.environment
    private static let t0 = CACurrentMediaTime()
    private static let file: FileHandle? = {
        guard let path = env["PROBE_LOG"] else { return nil }
        FileManager.default.createFile(atPath: path, contents: nil)
        return FileHandle(forWritingAtPath: path)
    }()

    static func add(_ text: String) {
        let ms = Int((CACurrentMediaTime() - t0) * 1000)
        let line = String(format: "%07d ", ms) + text + "\n"
        file?.write(Data(line.utf8))
        NSLog("PROBE %@", line)
    }
}

/// Sees each finger in the window. It never recognizes, so it takes no touch from anybody.
final class TouchSpy: UIGestureRecognizer, UIGestureRecognizerDelegate {
    static let shared = TouchSpy(target: nil, action: nil)

    func attach(_ window: UIWindow) {
        guard view == nil else { return }
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
        window.addGestureRecognizer(self)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        let p = touches.first?.location(in: nil) ?? .zero
        Log.add("touch down x=\(Int(p.x)) y=\(Int(p.y))")
        Watch.shared.kick()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        let p = touches.first?.location(in: nil) ?? .zero
        Log.add("touch up x=\(Int(p.x)) y=\(Int(p.y))")
        state = .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        Log.add("touch cancelled")
        state = .failed
    }

    func gestureRecognizer(_: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer) -> Bool { true }
}

/// Reads the transition of the UINavigationController below the stack, once for each frame.
/// It only reads. It runs while something happens, so that XCUITest sees an idle app.
final class Watch: NSObject {
    static let shared = Watch()
    weak var nav: UINavigationController?
    weak var owner: Owner?
    private var link: CADisplayLink?
    private var quietSince = 0.0
    private var active = false
    private var last = ""
    private var seen: Set<ObjectIdentifier> = []

    func kick() {
        quietSince = CACurrentMediaTime()
        find()
        if link == nil {
            link = CADisplayLink(target: self, selector: #selector(step))
            link?.add(to: .main, forMode: .common)
        }
    }

    private func find() {
        for scene in UIApplication.shared.connectedScenes {
            for window in (scene as? UIWindowScene)?.windows ?? [] {
                if window.isKeyWindow { TouchSpy.shared.attach(window) }
                if nav == nil, let root = window.rootViewController { nav = Watch.search(root) }
            }
        }
        guard let nav else { return }
        spy(nav.interactivePopGestureRecognizer, "edge")
        if #available(iOS 26.0, *) { spy(nav.interactiveContentPopGestureRecognizer, "content") }
    }

    private func spy(_ g: UIGestureRecognizer?, _ name: String) {
        guard let g, !seen.contains(ObjectIdentifier(g)) else { return }
        seen.insert(ObjectIdentifier(g))
        g.name = g.name ?? name
        g.addTarget(self, action: #selector(gesture(_:)))
        Log.add("found recognizer \(name) enabled=\(g.isEnabled) class=\(type(of: g))")
    }

    @objc private func gesture(_ g: UIGestureRecognizer) {
        guard g.state != .changed else { return }
        let names = ["possible", "began", "changed", "ended", "cancelled", "failed"]
        Log.add("recognizer \(g.name ?? "?") \(names[min(g.state.rawValue, 5)])")
    }

    private static func search(_ c: UIViewController) -> UINavigationController? {
        if let n = c as? UINavigationController { return n }
        for child in c.children { if let n = search(child) { return n } }
        return nil
    }

    static func title(_ c: UIViewController?) -> String { c?.navigationItem.title ?? c.map { _ in "?" } ?? "nil" }
    var stack: String { (nav?.viewControllers ?? []).map(Watch.title).joined(separator: ",") }

    @objc private func step() {
        guard let nav else { find(); return }
        if stack != last { last = stack; Log.add("uikit stack=[\(last)]") }
        if let c = nav.transitionCoordinator {
            quietSince = CACurrentMediaTime()
            guard !active else { return }
            active = true
            Log.add("T start interactive=\(c.isInteractive) animated=\(c.isAnimated) ms=\(Int(c.transitionDuration * 1000)) from=\(Watch.title(c.viewController(forKey: .from))) to=\(Watch.title(c.viewController(forKey: .to)))")
            c.notifyWhenInteractionChanges { x in
                Log.add("T release cancelled=\(x.isCancelled) percent=\(Int(x.percentComplete * 100))")
            }
            c.animate(alongsideTransition: nil) { x in Log.add("T done cancelled=\(x.isCancelled)") }
            if c.isInteractive { owner?.gestureBegan() } else { owner?.trigger("moving") }
        } else {
            if active { active = false; Log.add("T end"); owner?.gestureTop = nil }
            if CACurrentMediaTime() - quietSince > 1.0 { link?.invalidate(); link = nil }
        }
    }
}
