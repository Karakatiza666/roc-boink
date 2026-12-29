// The keyboard, the mouse and the focus of a game (core `Controls`; `boink_engine_input` of
// boink_engine.h). They start when the app has a `main.game`. Each event goes to the engine as it
// comes, and AppKit gets it as well, so the handlers and the controls of the page keep working. An
// app without a game sends nothing.
//
// Some events never come. A tracking loop of a control takes the release of the mouse, a key that
// goes up while Command is down has no `keyUp`, and the cursor leaves the window with no event.
// `refresh`, before each frame, compares with the state of the system and sends what is missing.

import AppKit
import BoinkEngine

/// A C function of a framework that AppKit has loaded, or nil. The link inputs of an app
/// (platforms/macos/main.roc) have no stub for that framework.
func systemSymbol(_ name: String) -> UnsafeMutableRawPointer? {
    dlsym(UnsafeMutableRawPointer(bitPattern: -2), name)  // RTLD_DEFAULT
}

final class DeviceInput {
    private weak var host: Host?
    private var monitor: Any?
    private var observers: [NSObjectProtocol] = []
    private(set) var active = false
    /// The key codes and the mouse buttons that the engine knows as down.
    private var keys: Set<UInt16> = []
    private var buttons: Set<Int> = []
    /// Whether the mouse holds a virtual button (`data-control`).
    private var holds = false
    /// Whether the last place that the engine got is in the window.
    private var inside = false
    let pads = Pads()

    init(_ host: Host) { self.host = host }

    /// The game of the app starts. A run of steps gives its own events, but for the step `devices-mac`.
    func begin(steps: Bool = false) {
        guard !active, !driven || steps, let host else { return }
        active = true
        let window = host.window
        window.acceptsMouseMovedEvents = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyUp, .flagsChanged]) { [weak self] event in
            self?.key(event)
            return event
        }
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: nil) { [weak self] _ in self?.focus(true) },
            center.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: nil) { [weak self] _ in self?.focus(false) },
            center.addObserver(forName: NSTextInputContext.keyboardSelectionDidChangeNotification, object: nil, queue: .main) { _ in KeyLabels.send() },
        ]
        KeyLabels.send()
        pads.begin()
        focus(window.isKeyWindow)
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers = []
        active = false
        pads.stop()
    }

    // MARK: Events

    private func send(_ what: Int, id: UInt64 = 0, _ x: Double = 0, _ y: Double = 0, _ z: Double = 0, _ w: Double = 0, at time: TimeInterval? = nil) {
        let ns = time.map(FrameDriver.nanoseconds) ?? UInt64.max  // BOINK_NO_TIME
        boink_engine_input(UInt32(what), id, Float(x), Float(y), Float(z), Float(w), ns)
    }

    /// The window has the focus or not. The engine lets go of every key and button without it.
    private func focus(_ on: Bool) {
        if !on {
            keys = []
            buttons = []
            holds = false
        }
        send(BOINK_INPUT_FOCUS, on ? 1 : 0)
    }

    func lock(_ on: Bool) {
        guard active else { return }
        inside = false
        send(BOINK_INPUT_LOCK, on ? 1 : 0)
    }

    /// Whether a text field of the page edits text: its keys are not for the game.
    private var editing: Bool { (host?.window.firstResponder as? NSText)?.isEditable ?? false }

    /// The bit of each modifier key in the flags of an event (`NX_DEVICE*KEYMASK` of IOKit).
    private static let modifierBits: [UInt16: UInt] = [
        0x3B: 0x1, 0x38: 0x2, 0x3C: 0x4, 0x37: 0x8, 0x36: 0x10, 0x3A: 0x20, 0x3D: 0x40, 0x3E: 0x2000,
    ]
    private static let capsLock: UInt16 = 0x39

    /// A key down, a key up or a change of the modifier keys.
    func key(_ event: NSEvent) {
        guard active, event.window == nil || event.window === host?.window else { return }
        let code = event.keyCode
        switch event.type {
        case .keyDown: key(code, down: true, again: event.isARepeat, at: event.timestamp)
        case .keyUp: key(code, down: false, at: event.timestamp)
        case .flagsChanged:
            if code == DeviceInput.capsLock {
                // The system tells a change of the lock, not the key: a press and a release.
                key(code, down: true, at: event.timestamp)
                key(code, down: false, at: event.timestamp)
            } else if let bit = DeviceInput.modifierBits[code] {
                key(code, down: event.modifierFlags.rawValue & bit != 0, at: event.timestamp)
            }
        default: break
        }
    }

    private func key(_ code: UInt16, down: Bool, again: Bool = false, at time: TimeInterval?) {
        if down { keys.insert(code) } else { keys.remove(code) }
        send(BOINK_INPUT_KEY, id: UInt64(KeyLabels.place(of: code)), down ? (again ? 1 : 0) : 2, editing ? 1 : 0, at: time)
    }

    /// A mouse, wheel or pinch event of the window.
    func mouse(_ event: NSEvent) {
        guard active, let host, event.window === host.window else { return }
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            guard event.buttonNumber < 5 else { return }
            move(event)
            // As on the web: the first button that goes down is the press of the pointer.
            if buttons.isEmpty, let n = control(event) {
                holds = true
                send(BOINK_INPUT_VIRTUAL, id: DeviceInput.mousePointer, Double(n), 1, at: event.timestamp)
            }
            buttons.insert(event.buttonNumber)
            send(BOINK_INPUT_BUTTON, id: UInt64(event.buttonNumber), 1, overSurface(event) ? 1 : 0, at: event.timestamp)
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            move(event)
            release(event.buttonNumber, at: event.timestamp)
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            move(event)
        case .scrollWheel:
            guard overSurface(event) else { return }
            // A wheel with notches gives lines, a trackpad gives points: 100 of them are one notch, as
            // on the web. AppKit's positive delta scrolls up.
            let precise = event.hasPreciseScrollingDeltas
            let x = -Double(event.scrollingDeltaX), y = -Double(event.scrollingDeltaY)
            let line = precise ? 1 : Host.lineHeight
            let notch = { (v: Double) in precise ? v / 100 : v.rounded(.awayFromZero) }
            send(BOINK_INPUT_WHEEL, x * line, y * line, notch(x), notch(y))
        case .magnify:
            let scale = 1 + Double(event.magnification)
            if scale > 0, overSurface(event) { send(BOINK_INPUT_ZOOM, log2(scale)) }
        default: break
        }
    }

    private func move(_ event: NSEvent) {
        guard let host else { return }
        if host.pointers.lock != nil {
            send(BOINK_INPUT_MOTION, Double(event.deltaX), Double(event.deltaY))
        } else {
            place(event.locationInWindow)
        }
    }

    private func place(_ location: NSPoint) {
        guard let host else { return }
        let (x, y) = host.viewportPoint(location)
        inside = true
        send(BOINK_INPUT_POINTER, x, y)
    }

    private func release(_ button: Int, at time: TimeInterval?) {
        if buttons.remove(button) == nil { return }
        send(BOINK_INPUT_BUTTON, id: UInt64(button), 0, at: time)
        if holds, buttons.isEmpty {
            holds = false
            send(BOINK_INPUT_VIRTUAL, id: DeviceInput.mousePointer, 0, 0, at: time)
        }
    }

    private static let mousePointer: UInt64 = 1

    /// The virtual button of the innermost element under the event that has a `data-control`.
    private func control(_ event: NSEvent) -> Int? {
        guard let host, host.pointers.lock == nil,
            let word = host.hitPath(event.locationInWindow).lazy.compactMap({ $0.attrs["data-control"] }).first,
            let n = UInt32(word), n < 32
        else { return nil }
        return Int(n)
    }

    /// Whether the event is on the surface of the frame loop. A game with no surface has the whole window.
    private func overSurface(_ event: NSEvent) -> Bool {
        guard let host else { return false }
        if boink_engine_frame_state() & 4 == 0 { return true }
        return (host.hitPath(event.locationInWindow).first?.view as? GpuSurface)?.ofFrameLoop ?? false
    }

    // MARK: Each frame

    /// Before a turn of the display link.
    func refresh() {
        guard active, let host else { return }
        let pressed = NSEvent.pressedMouseButtons
        for b in buttons where pressed & (1 << b) == 0 { release(b, at: nil) }
        for k in keys where !CGEventSource.keyState(.combinedSessionState, key: k) { key(k, down: false, at: nil) }
        if inside, buttons.isEmpty, host.pointers.lock == nil, let content = host.window.contentView {
            let p = content.convert(host.window.mouseLocationOutsideOfEventStream, from: nil)
            if !content.bounds.contains(p) {
                inside = false
                send(BOINK_INPUT_POINTER_LEAVE)
            }
        }
        GpuSurface.reportPlaces(host)
        pads.send()
    }
}

// MARK: - Key labels

/// What the keys show on the layout of the user, from the layout services of HIToolbox, and the
/// place of a key on an ISO keyboard.
enum KeyLabels {
    private typealias Source = @convention(c) () -> UnsafeMutableRawPointer?
    private typealias Property = @convention(c) (UnsafeMutableRawPointer, UnsafeRawPointer) -> UnsafeMutableRawPointer?
    private typealias Translate = @convention(c) (UnsafeRawPointer, UInt16, UInt16, UInt32, UInt32, UInt32, UnsafeMutablePointer<UInt32>, Int, UnsafeMutablePointer<Int>, UnsafeMutablePointer<UInt16>) -> Int32
    private typealias KeyboardType = @convention(c) () -> UInt8
    private typealias LayoutType = @convention(c) (Int16) -> UInt32

    private static let keyboardType = systemSymbol("LMGetKbdType").map { unsafeBitCast($0, to: KeyboardType.self) }
    private static let layoutType = systemSymbol("KBGetLayoutType").map { unsafeBitCast($0, to: LayoutType.self) }

    /// Whether the last used keyboard has the ISO form (`kKeyboardISO`, 'ISO ').
    private static var iso: Bool {
        guard let keyboardType, let layoutType else { return false }
        return layoutType(Int16(keyboardType())) == 0x4953_4F20
    }

    /// The key code of the place of a key. macOS swaps the codes of the key left of 1 and the key
    /// right of the left Shift on an ISO keyboard.
    static func place(of code: UInt16) -> UInt16 {
        switch code {
        case 0x0A: return iso ? 0x32 : code
        case 0x32: return iso ? 0x0A : code
        default: return code
        }
    }

    /// The keys that can show another character on another layout.
    private static let codes: [UInt16] = Array(0x00...0x23) + [0x25, 0x26, 0x27, 0x28, 0x29, 0x2A, 0x2B, 0x2C, 0x2D, 0x2E, 0x2F, 0x32, 0x5D, 0x5E]

    static func send() {
        guard let copySource = systemSymbol("TISCopyCurrentKeyboardLayoutInputSource").map({ unsafeBitCast($0, to: Source.self) }),
            let property = systemSymbol("TISGetInputSourceProperty").map({ unsafeBitCast($0, to: Property.self) }),
            let translate = systemSymbol("UCKeyTranslate").map({ unsafeBitCast($0, to: Translate.self) }),
            let name = systemSymbol("kTISPropertyUnicodeKeyLayoutData")?.load(as: UnsafeRawPointer?.self),
            let source = copySource()
        else { return }
        defer { Unmanaged<AnyObject>.fromOpaque(source).release() }
        // An input method without a layout of its own has no data: the last labels stay.
        guard let raw = property(source, name) else { return }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue()
        guard let layout = CFDataGetBytePtr(data) else { return }
        let type = UInt32(keyboardType?() ?? 40)
        var lines: [String] = []
        for code in codes {
            var dead: UInt32 = 0
            var count = 0
            var units = [UInt16](repeating: 0, count: 4)
            // `kUCKeyActionDisplay`, and a dead key shows its accent (`kUCKeyTranslateNoDeadKeysMask`).
            guard translate(layout, code, 3, 0, type, 1, &dead, units.count, &count, &units) == 0, count > 0 else { continue }
            let label = String(decoding: units.prefix(count), as: UTF16.self)
            if label.unicodeScalars.contains(where: { $0.value <= 0x20 || $0.value == 0x7F }) { continue }
            // One letter as on the key cap. `ß` has no single capital.
            let capital = label.uppercased()
            lines.append("\(place(of: code))\t\(capital.count == label.count ? capital : label)")
        }
        let text = Array(lines.joined(separator: "\n").utf8)
        text.withUnsafeBufferPointer { boink_engine_key_labels($0.baseAddress, $0.count) }
    }
}

// MARK: - Moves of the focus

extension Host {
    /// A post of the game to the menu (`Controls.port`): 0 next, 1 previous, 2 up, 3 down, 4 left, 5 right,
    /// 6 press. It works without the setting "Keyboard navigation" of the system.
    func moveFocus(_ action: UInt32) {
        var views: [NSView] = []
        root.walk { n in
            guard let view = n.view, view.window === window, !view.isHiddenOrHasHiddenAncestor else { return }
            let target = (view as? NSScrollView)?.documentView ?? view
            guard target is NSControl || target is NSTextView, target.acceptsFirstResponder, (target as? NSControl)?.isEnabled ?? true else { return }
            views.append(target)
        }
        let first = window.firstResponder as? NSView
        // A text field that edits has the field editor of the window as the first responder.
        let now = ((first as? NSText)?.delegate as? NSView) ?? first
        let at = views.firstIndex { $0 === now }
        if action == 6 {
            if let at { (views[at] as? NSControl)?.performClick(nil) }
            return
        }
        guard let next = Host.nextFocus(views.map { Center($0.convert($0.bounds, to: nil)) }, from: at, action) else { return }
        if window.makeFirstResponder(views[next]) { views[next].scrollToVisible(views[next].bounds) }
    }

    /// The center of a box in window coordinates, y up. Not CGFloat: a collection of it needs a library that no app links.
    struct Center {
        let x: Double, y: Double
        init(_ box: NSRect) { (x, y) = (Double(box.midX), Double(box.midY)) }
    }

    /// The index of the box that gets the focus.
    static func nextFocus(_ boxes: [Center], from: Int?, _ action: UInt32) -> Int? {
        if boxes.isEmpty { return nil }
        guard let from else { return action == 1 ? boxes.count - 1 : 0 }
        if action == 0 { return (from + 1) % boxes.count }
        if action == 1 { return (from + boxes.count - 1) % boxes.count }
        let a = boxes[from]
        var best: (index: Int, cost: Double)?
        for (i, b) in boxes.enumerated() where i != from {
            let dx = b.x - a.x, dy = b.y - a.y
            let along: Double, across: Double
            switch action {
            case 2: (along, across) = (dy, abs(dx))
            case 3: (along, across) = (-dy, abs(dx))
            case 4: (along, across) = (-dx, abs(dy))
            default: (along, across) = (dx, abs(dy))
            }
            if along <= 1 { continue }
            let cost = along + 2 * across
            if best == nil || cost < best!.cost { best = (i, cost) }
        }
        return best?.index
    }
}
