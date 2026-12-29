// The fingers, the keyboard, the gamepads and the motor of a game (core `Controls`; `boink_engine_input` of boink_engine.h), and the
// moves of the focus. They start when the app has a `main.game`. An app without a game sends nothing. The page gets each event too, so
// its buttons keep working. The Kotlin twins are Devices.kt and VirtualButtons.kt. Pads.swift is the file of the macOS host.
import QuartzCore
import SwiftUI
import UIKit

@MainActor final class Devices {
    private unowned let host: LiveHost
    private let pads = Pads()
    private let phone = Motors(nil)
    private let fingers = Fingers()
    private let keys = Keys()
    private(set) var active = false
    /// The text fields with the focus.
    private var writing = Set<NodeKey>()

    init(_ host: LiveHost) { self.host = host }

    /// After each turn: the game of the app can start with it, and an element under a finger can leave.
    func turned() {
        if active {
            watch()
            return fingers.leave { !self.presses($0) }
        }
        guard host.frames.playing else { return }
        active = true
        pads.begin()
        keys.begin { [weak self] in self?.key($0, $1, $2) }
        focus(UIApplication.shared.applicationState == .active)
        watch()
    }

    private func watch() {
        if let window = UIApplication.shared.connectedScenes.lazy.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first { fingers.watch(window) }
    }

    /// Before each frame.
    func refresh() {
        watch()
        GpuSurfaceView.reportPlaces()
        pads.send()
    }

    func focus(_ on: Bool) {
        guard active else { return }
        send(BOINK_INPUT_FOCUS, on ? 1 : 0)
    }

    /// A key by its HID usage.
    func key(_ code: Int, _ down: Bool, _ time: TimeInterval) {
        send(BOINK_INPUT_KEY, id: UInt64(code), down ? 0 : 2, writing.isEmpty ? 0 : 1, at: time)
    }

    func writes(_ field: NodeKey, _ on: Bool) {
        if on { writing.insert(field) } else { writing.remove(field) }
    }

    /// The element still takes a finger: it is in the page, and no screen or dialog is over it.
    func presses(_ key: NodeKey) -> Bool {
        guard let node = host.mirror.live(key) else { return false }
        return !Screens.dropped(host.mirror, node)
    }

    /// The number of elements around `key`.
    func depth(_ key: NodeKey) -> Int {
        var at = host.mirror.live(key), n = 0
        while let up = at?.parent {
            at = host.mirror.node(up)
            n += 1
        }
        return n
    }

    /// `boink_host_parts.rumble`. Pad 4 is the motor of the phone.
    func rumble(_ pad: UInt32, _ device: UInt64, low: Float, high: Float, ms: UInt32) {
        if pad < 4 { pads.rumble(device, low: low, high: high, ms: ms) } else { phone.play(low: low, high: high, ms: ms) }
    }

    func send(_ what: Int, id: UInt64 = 0, _ x: Double = 0, _ y: Double = 0, _ z: Double = 0, at time: TimeInterval? = nil) {
        boink_engine_input(UInt32(what), id, Float(x), Float(y), Float(z), 0, time.map(FrameDriver.nanoseconds) ?? UInt64.max)  // BOINK_NO_TIME
    }

    // MARK: The focus

    /// A post of the game to the menu (`Controls.port`): 0 next, 1 previous, 2 up, 3 down, 4 left, 5 right, 6 press. The buttons and the
    /// switches of the page take part. An iPhone has no focus of its own without a keyboard, so the host draws it (`MarkView`).
    func moveFocus(_ action: UInt32) {
        let there = Mark.all.allObjects.filter { $0.takesFocus && $0.isSeen && presses($0.key) }
            .map { ($0.key, $0.convert($0.bounds, to: nil)) }
            .sorted { ($0.1.minY, $0.1.minX) < ($1.1.minY, $1.1.minX) }
        let at = there.firstIndex { $0.0 == host.ring }
        if action == 6 {
            guard let at, let node = host.screen.nodes[there[at].0] else { return }
            if node.tag == "button" { host.press(node.key) } else { host.event(node.key, "change", node.flag("checked") ?? false ? "false" : "true") }
            return
        }
        // The rule has y up.
        let centers = there.map { FocusOrder.Center($0.1.applying(CGAffineTransform(scaleX: 1, y: -1))) }
        if let next = FocusOrder.next(centers, from: at, action) { host.ring = there[next].0 }
    }
}

/// The fingers of the window: those on the elements with `data-control`, and those on the surface of the frame loop (anywhere, for a game
/// without a surface). It never recognizes
/// anything, so the page gets every touch as well.
private final class Fingers: UIGestureRecognizer, UIGestureRecognizerDelegate {
    /// The small id of a finger on the surface (the engine takes ids below 2^24).
    private var touches: [ObjectIdentifier: UInt64] = [:]
    private var lastId: UInt64 = 0
    /// The finger that is also the mouse, as in a browser.
    private var first: ObjectIdentifier?
    private struct Hold { let element: NodeKey, button: Int, id: UInt64, scrolls: [UIPanGestureRecognizer] }
    private var held: [ObjectIdentifier: Hold] = [:]

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesEnded = false
        delegate = self
    }

    func watch(_ window: UIWindow) {
        if view === window { return }
        view?.removeGestureRecognizer(self)
        window.addGestureRecognizer(self)
    }

    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
    func gestureRecognizer(_: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer) -> Bool { true }

    private var devices: Devices { LiveHost.shared.devices }

    private func newId() -> UInt64 {
        lastId = lastId % 0xFFFFFF + 1
        return lastId
    }

    override func touchesBegan(_ all: Set<UITouch>, with event: UIEvent) {
        if LiveHost.shared.ring != nil { LiveHost.shared.ring = nil }
        for t in all {
            let key = ObjectIdentifier(t), p = t.location(in: nil)
            if let mark = Mark.control(at: p) {
                // The page does not scroll away under a finger that holds a button.
                let scrolls = mark.scrollers.map(\.panGestureRecognizer).filter(\.isEnabled)
                for s in scrolls { s.isEnabled = false }
                let hold = Hold(element: mark.key, button: mark.button!, id: newId(), scrolls: scrolls)
                held[key] = hold
                devices.send(BOINK_INPUT_VIRTUAL, id: hold.id, Double(hold.button), 1, at: t.timestamp)
            } else if onGame(t.view) {
                let id = newId()
                touches[key] = id
                devices.send(BOINK_INPUT_TOUCH, id: id, p.x, p.y, 0, at: t.timestamp)
                if first != nil { continue }
                first = key
                devices.send(BOINK_INPUT_POINTER, p.x, p.y, at: t.timestamp)
                devices.send(BOINK_INPUT_BUTTON, 1, 1, at: t.timestamp)
            }
        }
    }

    override func touchesMoved(_ all: Set<UITouch>, with event: UIEvent) {
        for t in all {
            let key = ObjectIdentifier(t), p = t.location(in: nil)
            guard let id = touches[key] else { continue }
            devices.send(BOINK_INPUT_TOUCH, id: id, p.x, p.y, 1, at: t.timestamp)
            if key == first { devices.send(BOINK_INPUT_POINTER, p.x, p.y, at: t.timestamp) }
        }
    }

    override func touchesEnded(_ all: Set<UITouch>, with event: UIEvent) { end(all, event, phase: 2) }
    override func touchesCancelled(_ all: Set<UITouch>, with event: UIEvent) { end(all, event, phase: 3) }

    private func end(_ all: Set<UITouch>, _ event: UIEvent, phase: Double) {
        for t in all {
            let key = ObjectIdentifier(t), p = t.location(in: nil)
            if let id = touches.removeValue(forKey: key) {
                devices.send(BOINK_INPUT_TOUCH, id: id, p.x, p.y, phase, at: t.timestamp)
                if key == first {
                    first = nil
                    devices.send(BOINK_INPUT_POINTER, p.x, p.y, at: t.timestamp)
                    devices.send(BOINK_INPUT_BUTTON, 0, at: t.timestamp)
                    devices.send(BOINK_INPUT_POINTER_LEAVE, at: t.timestamp)
                }
            }
            letGo(key, at: t.timestamp)
        }
        // Ready for the next finger.
        if !(event.allTouches ?? []).contains(where: { $0.phase != .ended && $0.phase != .cancelled }) { state = .failed }
    }

    private func letGo(_ key: ObjectIdentifier, at time: TimeInterval?) {
        guard let hold = held.removeValue(forKey: key) else { return }
        for s in hold.scrolls { s.isEnabled = true }
        devices.send(BOINK_INPUT_VIRTUAL, id: hold.id, Double(hold.button), 0, at: time)
    }

    /// The fingers on elements that are `gone` let go.
    func leave(_ gone: (NodeKey) -> Bool) {
        for (key, hold) in held where gone(hold.element) { letGo(key, at: nil) }
    }

    private func onGame(_ view: UIView?) -> Bool {
        // Bit 2: the game draws on a surface.
        if boink_engine_frame_state() & 4 == 0 { return true }
        return view.map { sequence(first: $0, next: \.superview).contains { ($0 as? GpuSurfaceView)?.ofFrameLoop ?? false } } ?? false
    }
}

/// The keys of a hardware keyboard, by their HID usage. The framework is loaded when a game starts, as for the gamepads.
@MainActor private final class Keys {
    private typealias Changed = @convention(block) (AnyObject?, AnyObject?, Int, Bool) -> Void
    private var send: ((Int, Bool, TimeInterval) -> Void)?

    func begin(_ send: @escaping (Int, Bool, TimeInterval) -> Void) {
        self.send = send
        NotificationCenter.default.addObserver(forName: Notification.Name("GCKeyboardDidConnectNotification"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.listen() }
        }
        listen()
    }

    private func listen() {
        guard let type = NSClassFromString("GCKeyboard") as? NSObject.Type,
            let keyboard = type.perform(NSSelectorFromString("coalescedKeyboard"))?.takeUnretainedValue() as? NSObject,
            let input = Pads.value(keyboard, "keyboardInput") as? NSObject
        else { return }
        // GameController calls it on the main queue.
        let changed: Changed = { [weak self] _, _, code, down in
            let time = CACurrentMediaTime()
            MainActor.assumeIsolated { self?.send?(code, down, time) }
        }
        input.setValue(unsafeBitCast(changed, to: AnyObject.self), forKey: "keyChangedHandler")
    }
}

/// The place in the window of an element that a finger or the focus of the game can reach. It takes no touch itself.
final class Mark: UIView {
    static let all = NSHashTable<Mark>.weakObjects()

    var key: NodeKey
    /// `data-control`: the virtual button, 0 to 31.
    var button: Int?
    var takesFocus = false

    init(_ key: NodeKey) {
        self.key = key
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        Mark.all.add(self)
    }

    required init?(coder: NSCoder) { fatalError("Mark is not archived") }

    private var around: some Sequence<UIView> { sequence(first: self as UIView, next: \.superview) }

    var scrollers: [UIScrollView] { around.compactMap { $0 as? UIScrollView } }

    var isSeen: Bool { window != nil && !around.contains(where: \.isHidden) && !bounds.isEmpty }

    /// `point` of the window is on the element, and no scroll view hides it there.
    private func has(_ point: CGPoint) -> Bool {
        isSeen && around.allSatisfy { v in (v !== self && !v.clipsToBounds) || v.bounds.contains(v.convert(point, from: nil)) }
    }

    /// The innermost element with `data-control` under a finger.
    @MainActor static func control(at point: CGPoint) -> Mark? {
        let devices = LiveHost.shared.devices
        return all.allObjects.filter { $0.button != nil && $0.has(point) && devices.presses($0.key) }.max { devices.depth($0.key) < devices.depth($1.key) }
    }
}

struct MarkView: UIViewRepresentable {
    let key: NodeKey
    let button: Int?
    let takesFocus: Bool

    func makeUIView(context: Context) -> Mark { Mark(key) }

    func updateUIView(_ view: Mark, context: Context) {
        view.key = key
        view.button = button
        view.takesFocus = takesFocus
    }
}
