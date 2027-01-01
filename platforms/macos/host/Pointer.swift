// Pointer events (row EV7, docs ev-events 6.4): the ten events of `core.Input` on the macOS host.
//
// In the AppKit idiom of Hover.swift and Shortcuts.swift no view gets a recognizer or a subclass of
// its own. One local event monitor sees every mouse, wheel, pinch and pen event of the window before
// AppKit does, hit-tests once, walks up from the node under the pointer to the ones that listen, and
// sends the typed wire of `Input.pointer` and `Input.wheel` (ev-events 7): the 22 numbers of a
// pointer event (hundredths of a point for the position, the box of the node whose handler runs, the
// movement and the contact; thousandths for the pressures; microseconds for the time) and, for a
// handler that reads the samples of a move (mode bit 256), the held moves after a `;`. The event then
// goes on to AppKit unchanged, so the controls keep working; only `|prevent` on `wheel` and
// `contextmenu` takes it.
//
// An event goes to the handlers from the target up, each once, the nearest first, and a handler with
// `|stop` ends the walk after it; `hover` and `lock` do not bubble.
//
// Capture (`onpointerdown|capture`, mode bit 128): the nearest such handler on the path of a press
// takes the pointer; its moves, release and cancel go to that element and its path, wherever the
// pointer is, until the release or cancel (G7); a window that resigns the key sends `pointercancel`
// to it. `ctx.release_pointer!(id)` lets it go (`boink_host_pointer`).
//
// Lock (`onpointerdown|lock`, mode bit 512): `CGAssociateMouseAndMouseCursorPosition(0)` and a hidden
// cursor, the moves (`movement` from `deltaX`/`deltaY`) go to the locking element; the nearest `onlock`
// at or above it hears `true` and `false`; Escape, `ctx.unlock_pointer!()` and a window that resigns
// the key end it.
//
// A click is a press and a release on one element (the common ancestor of the two): `click` for the
// primary button (`clickCount` is `e.clicks`), `auxclick` for another. A control (button, checkbox,
// slider, pop-up, segmented control) acts in its own tracking loop, which takes the release from
// the monitor: its action (`change`, `input`, a button's own `click`) runs first, then the host sends
// `pointerup` and the `click` of the elements around it (`resolveTracking`, a run loop block that
// runs when the loop ended), so every handler of one action sees the committed value (G4).
//
// Pen: `.tabletPoint` events give pressure, tilt, rotation (twist) and tangential pressure; the
// kind is Pen while `tabletProximity` says a pen is near. Samples: a move for a samples reader is held
// for the run loop pass (`isMouseCoalescingEnabled` is off once such a handler exists) and sent with
// every held move; `predicted` is empty. The Linux test host's twin of this file is linux_host.zig
// (section "Pointer events").

import AppKit
import BoinkEngine

/// The mode bits of a handler (`Attr.On`, the HANDLER record's `mode`) that the pointer reads.
private let modePrevent: UInt32 = 32
private let modeStop: UInt32 = 64
private let modeCapture: UInt32 = 128
private let modeSamples: UInt32 = 256
private let modeLock: UInt32 = 512

/// One pointer event as the host sends it, before its wire. Points are in the viewport: from the
/// top-left of the window's content view, in points (CSS px).
struct PointerInput {
    var x = 0.0
    var y = 0.0
    /// The wire's `B`: 1 primary, 2 middle, 3 secondary, 4 back, 5 forward; 0 for a move.
    var button = 0
    /// The wire's modifier bits: 1 Command, 2 Shift, 4 Option, 8 Control (`Input.mods_of`).
    var mods = 0
    /// 0 mouse, 1 pen, 3 keyboard.
    var kind = 0
    var id = 1
    var clicks = 0
    /// Seconds on the system uptime clock.
    var time = 0.0
    var pressure = 0.0
    var tangential = 0.0
    var tiltX = 0.0
    var tiltY = 0.0
    var twist = 0.0
    var dx = 0.0
    var dy = 0.0
}

/// A pointer that is down: the W3C bits of the buttons held, the wire button of the press, the node
/// it went down on and the one that captured it.
struct HeldPointer {
    var bits = 0
    var button = 1
    var down: Node?
    var capture: Node?
}

/// What the host keeps of the pointer between events.
struct PointerState {
    /// The pointers that are down, by pointer id (a mouse 1, a pen 2).
    var held: [Int: HeldPointer] = [:]
    /// The element that holds the pointer lock.
    var lock: Node?
    /// A `ctx.unlock_pointer!()` of the turn that is running: it ends the lock after the turn.
    var unlockAsked = false
    /// Whether a handler of a pointer event is mounted (the monitor does nothing before).
    var used = false
    /// A pen is near the tablet (`tabletProximity`).
    var penNear = false
    /// The window of the last pointer event the host took (MS-W2: a window, a sheet or a popover).
    weak var window: NSWindow?
    /// The moves held for a samples reader until the run loop pass ends, and their path.
    var pending: [PointerInput] = []
    var pendingPath: [Node] = []
    var flushScheduled = false
}

/// Where `boink_host_pointer` goes: the host, set when it is made.
final class PointerCalls {
    weak var host: Host?
}

let pointerCalls = PointerCalls()

/// The engine asks for the pointer (Ctx.release_pointer!, Ctx.unlock_pointer!), inside a turn.
@_cdecl("boink_host_pointer")
public func boinkHostPointer(_ what: UInt32, _ id: UInt64) {
    pointerCalls.host?.pointerAsked(Int(what), Int(truncatingIfNeeded: id))
}

extension Host {
    /// A CSS line in points: what a wheel of lines scrolls by.
    static let lineHeight = 10.0

    // MARK: Geometry

    /// A location in `window` in its viewport (from the top-left of its content view). Each
    /// window, sheet and popover of the host is a viewport of its own (MS-W2).
    func viewportPoint(_ p: NSPoint, in window: NSWindow) -> (Double, Double) {
        guard let content = window.contentView else { return (Double(p.x), Double(p.y)) }
        let q = content.convert(p, from: nil)
        return (Double(q.x), Double(content.isFlipped ? q.y : content.bounds.height - q.y))
    }

    /// The border box of a node in the viewport of its window (zero for a node with no view).
    func box(of n: Node) -> NSRect {
        guard let view = shownView(n), let content = (view.window ?? window).contentView else { return .zero }
        let r = content.convert(view.bounds, from: view)
        let top = content.isFlipped ? r.minY : content.bounds.height - r.maxY
        return NSRect(x: r.minX, y: top, width: r.width, height: r.height)
    }

    /// The nodes from the one that shows `view` (or an ancestor view) up to the root, nearest first.
    func nodePath(under view: NSView?) -> [Node] {
        var cursor = view
        var node: Node?
        while let v = cursor, node == nil {
            node = byView[ObjectIdentifier(v)]
            cursor = v.superview
        }
        return nodePath(of: node)
    }

    /// The nodes from `node` up to the root, nearest first. A dialog or sheet ends the path:
    /// it is a window of its own.
    func nodePath(of node: Node?) -> [Node] {
        var path: [Node] = []
        var cursor = node
        while let n = cursor {
            path.append(n)
            cursor = Host.isModal(n) ? nil : n.parent
        }
        return path
    }

    /// Whether `window` shows the host's nodes: the window of a page (a `<window>`, the implicit
    /// window, a sheet) or of a popover.
    func hostsPointer(_ window: NSWindow) -> Bool {
        if (windowPages + sheetPages).contains(where: { $0.window === window }) { return true }
        return popovers.contains { $0.popover.contentViewController?.view.window === window }
    }

    /// The path under a location in `window`.
    func hitPath(_ location: NSPoint, in window: NSWindow) -> [Node] {
        guard let content = window.contentView, let frame = content.superview else { return [] }
        return nodePath(under: content.hitTest(frame.convert(location, from: nil)))
    }

    /// The elements of `path` that listen for `hover`, outermost first.
    func hoverChain(_ path: [Node]) -> [Node] {
        path.filter { $0.listeners["hover"] != nil }.reversed()
    }

    // MARK: The wire

    static func hundredths(_ v: Double) -> Int { Int((v * 100).rounded()) }

    static func thousandths(_ v: Double) -> Int { Int((v * 1000).rounded()) }

    /// The wire of a pointer event at `node` (`Input.pointer`): `X Y LX LY LW LH MX MY B BS F K ID CL T P
    /// TP TX TY TW CW CH`, then for a samples reader `;` and the six numbers of each sample.
    func pointerWire(_ i: PointerInput, button: Int, buttons: Int, clicks: Int, pressure: Double, at node: Node, samples: [PointerInput]? = nil) -> [UInt8] {
        let b = box(of: node)
        let minX = Double(b.minX)
        let minY = Double(b.minY)
        var nums: [Int] = [
            Host.hundredths(i.x), Host.hundredths(i.y), Host.hundredths(i.x - minX), Host.hundredths(i.y - minY),
            Host.hundredths(Double(b.width)), Host.hundredths(Double(b.height)), Host.hundredths(i.dx), Host.hundredths(i.dy),
            button, buttons, i.mods | 16, i.kind, i.id, clicks, Int((i.time * 1_000_000).rounded()),
            Host.thousandths(pressure), Host.thousandths(i.tangential),
            Host.hundredths(i.tiltX * 90), Host.hundredths(i.tiltY * 90), Host.hundredths(i.twist), 100, 100,
        ]
        var text = nums.map { String($0) }.joined(separator: " ")
        if let samples {
            var groups: [String] = []
            for s in samples {
                nums = [
                    Host.hundredths(s.x), Host.hundredths(s.y), Host.hundredths(s.x - minX), Host.hundredths(s.y - minY),
                    Host.thousandths(s.pressure), Int((s.time * 1_000_000).rounded()),
                ]
                groups.append(nums.map { String($0) }.joined(separator: " "))
            }
            text += ";" + groups.joined(separator: " ")
        }
        return Array(text.utf8)
    }

    /// The W3C bit of the wire button `b`.
    static func buttonBit(_ b: Int) -> Int {
        switch b {
        case 1: return 1
        case 2: return 4
        case 3: return 2
        case 4: return 8
        default: return 16
        }
    }

    /// The wire's modifier bits of AppKit's flags: Command is primary, Control secondary (`Input.Mods`).
    static func modBits(_ flags: NSEvent.ModifierFlags) -> Int {
        var bits = 0
        if flags.contains(.command) { bits |= 1 }
        if flags.contains(.shift) { bits |= 2 }
        if flags.contains(.option) { bits |= 4 }
        if flags.contains(.control) { bits |= 8 }
        return bits
    }

    // MARK: Delivery

    /// The handlers of `event` on `path`, nearest first, as engine events with their payload; a handler
    /// with `|stop` ends the walk after it. `prevented`: one of them has `|prevent`.
    func collect(_ path: [Node], _ event: String, _ payload: (Node, Listener) -> [UInt8]) -> (events: [(UInt64, UInt32, [UInt8])], prevented: Bool) {
        var events: [(UInt64, UInt32, [UInt8])] = []
        var prevented = false
        for n in path {
            guard let l = n.listeners[event], let block = route(n) else { continue }
            events.append((block, l.handler, payload(n, l)))
            if l.mode & modePrevent != 0 { prevented = true }
            if l.mode & modeStop != 0 { break }
        }
        return (events, prevented)
    }

    /// `event` to the handlers on `path`, one turn each and one layout pass. The number of handlers
    /// that ran, and whether one had `|prevent`.
    @discardableResult
    func deliver(_ path: [Node], _ event: String, _ i: PointerInput, button: Int, buttons: Int, clicks: Int, pressure: Double) -> (count: Int, prevented: Bool) {
        let r = collect(path, event) { n, _ in
            self.pointerWire(i, button: button, buttons: buttons, clicks: clicks, pressure: pressure, at: n)
        }
        send(r.events, as: .event)
        return (r.events.count, r.prevented)
    }

    /// One event at `n` alone (no walk up): a control's own action. Whether it ran.
    @discardableResult
    func fireAt(_ n: Node, _ event: String, _ text: String) -> Bool {
        guard let l = n.listeners[event], let block = route(n) else { return false }
        send(block, l.handler, Array(text.utf8))
        return true
    }

    // MARK: Press, move, release, cancel

    /// The pointer goes down on the node at the front of `path`: `pointerdown` (and `contextmenu` for the
    /// secondary button), the capture and the lock the handlers on the path ask for.
    @discardableResult
    func pointerDown(_ i: PointerInput, path: [Node]) -> (count: Int, prevented: Bool) {
        var held = pointers.held[i.id] ?? HeldPointer(bits: 0, button: i.button, down: path.first, capture: nil)
        held.bits |= Host.buttonBit(i.button)
        held.button = i.button
        held.capture = nil
        var lock: Node?
        for n in path {
            guard let l = n.listeners["pointerdown"] else { continue }
            if l.mode & modeCapture != 0, held.capture == nil { held.capture = n }
            if l.mode & modeLock != 0, lock == nil { lock = n }
        }
        pointers.held[i.id] = held
        var r = deliver(path, "pointerdown", i, button: i.button, buttons: held.bits, clicks: 0, pressure: i.pressure)
        if i.button == 3 {
            let m = deliver(path, "contextmenu", i, button: 3, buttons: held.bits, clicks: 0, pressure: 0)
            r.count += m.count
            r.prevented = r.prevented || m.prevented
        }
        if let lock { beginLock(lock) }
        return r
    }

    /// The node that captured the pointer, while it is mounted.
    func captureNode(_ held: HeldPointer?) -> Node? { held?.capture }

    /// The pointer moves: the hover chain (not while it is captured or locked), then `pointermove` to the
    /// capturing or locking element, else to the handlers on `path`.
    func pointerMoved(_ i: PointerInput, path: [Node]) {
        let captured = captureNode(pointers.held[i.id])
        if captured == nil, pointers.lock == nil { hover(hoverChain(path), time: i.time) }
        var target = path
        if let c = captured { target = nodePath(of: c) } else if let l = pointers.lock { target = nodePath(of: l) }
        let reads = target.contains { ($0.listeners["pointermove"]?.mode ?? 0) & modeSamples != 0 }
        if !reads {
            sendMove(i, target, samples: nil)
            return
        }
        // A samples reader: the moves of the run loop pass go together, the last one is the event.
        pointers.pending.append(i)
        pointers.pendingPath = target
        if !pointers.flushScheduled {
            pointers.flushScheduled = true
            RunLoop.main.perform(inModes: [.common]) { [weak self] in self?.flushMoves() }
        }
    }

    /// The held moves of a samples reader, as one event.
    func flushMoves() {
        pointers.flushScheduled = false
        let all = pointers.pending
        let path = pointers.pendingPath
        pointers.pending = []
        pointers.pendingPath = []
        guard !halted, let last = all.last else { return }
        sendMove(last, path, samples: all)
    }

    func sendMove(_ i: PointerInput, _ target: [Node], samples: [PointerInput]?) {
        let bits = pointers.held[i.id]?.bits ?? 0
        let r = collect(target, "pointermove") { n, l in
            self.pointerWire(i, button: 0, buttons: bits, clicks: 0, pressure: i.pressure, at: n,
                             samples: l.mode & modeSamples != 0 ? (samples ?? [i]) : nil)
        }
        send(r.events, as: .event)
    }

    /// Whether `n` is a control that acts in its own tracking loop.
    func isControl(_ n: Node) -> Bool {
        ["button", "checkbox", "switch", "radio", "stepper", "slider", "dropdown", "segmented", "file-button", "link", "disclosure", "date-picker", "time-picker", "color-picker"].contains { Host.elementName($0) == n.name }
    }

    /// A control's action at the release, for a run with no AppKit tracking (a spec step): a button's
    /// `click` (a form's `submit` for a submit button), a link's `click` and then its `href`, a checkbox's or switch's `change` to the opposite of its state, a radio's `change`, a disclosure's `toggle`.
    @discardableResult
    func controlActs(_ c: Node, _ i: PointerInput) -> Int {
        if c.name == Host.elementName("button") {
            if c.attrs["submit"] != nil {
                submit(from: c)
                return 1
            }
            return deliver([c], "click", i, button: 1, buttons: 0, clicks: max(1, i.clicks), pressure: 0).count
        }
        if c.name == Host.elementName("link") {
            let ran = deliver([c], "click", i, button: 1, buttons: 0, clicks: max(1, i.clicks), pressure: 0).count
            follow(c)
            return ran + (c.attrs["href"] == nil ? 0 : 1)
        }
        if c.name == Host.elementName("disclosure") {
            return fireAt(c, "toggle", c.attrs["open"] == "true" ? "false" : "true") ? 1 : 0
        }
        if c.name == Host.elementName("radio") {
            return fireAt(c, "change", "true") ? 1 : 0
        }
        if c.name == Host.elementName("checkbox") || c.name == Host.elementName("switch") {
            return fireAt(c, "change", c.attrs["checked"] == "true" ? "false" : "true") ? 1 : 0
        }
        return 0
    }

    /// The pointer goes up on the node at the front of `path`: `pointerup` to the capturing element or the
    /// path, then `click` (`auxclick` for another button) to the common ancestor of the press and the
    /// release, and the elements above it. A control acts first (`spec`: here, else AppKit did) and gets
    /// no click of its own. The number of handlers that ran. Without a press of this pointer it does
    /// nothing, unless `spec`.
    @discardableResult
    func pointerUp(_ i: PointerInput, path: [Node], spec: Bool = false) -> Int {
        let held = pointers.held[i.id]
        if held == nil, !spec { return 0 }
        let down = held?.down ?? path.first
        let target = captureNode(held).map { nodePath(of: $0) } ?? path
        let rest = (held?.bits ?? 0) & ~Host.buttonBit(i.button)
        var clickPath: [Node] = []
        if let down, let release = target.first {
            let around = nodePath(of: down)
            if let common = around.first(where: { a in nodePath(of: release).contains { $0 === a } }) {
                clickPath = nodePath(of: common)
            }
        }
        var acting: Node?
        if i.button == 1, let c = clickPath.first, c === down, c === target.first, isControl(c) {
            acting = c
            clickPath.removeFirst()
        }
        var count = 0
        if spec, let c = acting { count += controlActs(c, i) }
        count += deliver(target, "pointerup", i, button: i.button, buttons: rest, clicks: 0, pressure: i.pressure).count
        if rest == 0 { pointers.held[i.id] = nil } else { pointers.held[i.id]?.bits = rest }
        count += deliver(clickPath, i.button == 1 ? "click" : "auxclick", i, button: i.button, buttons: 0, clicks: max(1, i.clicks), pressure: 0).count
        return count
    }

    /// The pointer is cancelled (a window that resigned the key, an app's `pointer-cancel`): `pointercancel`
    /// to the capturing element or the path, and the pointer is up.
    @discardableResult
    func pointerCancel(_ i: PointerInput, path: [Node]) -> Int {
        let target = captureNode(pointers.held[i.id]).map { nodePath(of: $0) } ?? path
        let n = deliver(target, "pointercancel", i, button: 0, buttons: 0, clicks: 0, pressure: 0).count
        pointers.held[i.id] = nil
        return n
    }

    // MARK: Wheel

    /// A wheel turn or a pinch at the viewport point (`Input.wheel`: `X Y DX DY DZ Z F`, CSS px, `zoom` for a
    /// pinch or Control with the wheel). Whether a handler had `|prevent`.
    @discardableResult
    func wheel(path: [Node], x: Double, y: Double, dx: Double, dy: Double, zoom: Bool, mods: Int) -> (count: Int, prevented: Bool) {
        let nums = [Host.hundredths(x), Host.hundredths(y), Host.hundredths(dx), Host.hundredths(dy), 0, zoom ? 1 : 0, mods]
        let payload = Array(nums.map { String($0) }.joined(separator: " ").utf8)
        let r = collect(path, "wheel") { _, _ in payload }
        send(r.events, as: .event)
        return (r.events.count, r.prevented)
    }

    // MARK: Lock

    func beginLock(_ n: Node) {
        pointers.lock = n
        if !Host.scripted {
            CGAssociateMouseAndMouseCursorPosition(0)
            NSCursor.hide()
        }
        devices.lock(true)
        tellLock(n, true)
    }

    /// End the pointer lock: the cursor is back, and the nearest `onlock` at or above the element hears `false`.
    func endLock() {
        guard let n = pointers.lock else { return }
        pointers.lock = nil
        devices.lock(false)
        if !Host.scripted {
            CGAssociateMouseAndMouseCursorPosition(1)
            NSCursor.unhide()
        }
        tellLock(n, false)
    }

    func tellLock(_ n: Node, _ on: Bool) {
        var cursor: Node? = n
        while let c = cursor {
            if fireAt(c, "lock", on ? "true" : "false") { return }
            cursor = c.parent
        }
    }

    /// `boink_host_pointer`: 1 lets pointer `id` go (its capture ends, no event), 2 asks to end the lock
    /// (after the turn: `settlePointer`).
    func pointerAsked(_ what: Int, _ id: Int) {
        if what == 1 {
            pointers.held[id]?.capture = nil
        } else {
            pointers.unlockAsked = true
        }
    }

    /// After a turn: the lock that `ctx.unlock_pointer!()` asked to end.
    func settlePointer() {
        guard pointers.unlockAsked else { return }
        pointers.unlockAsked = false
        endLock()
    }

    /// Escape ends the pointer lock: true when it did (the key is taken).
    func lockKey(_ word: String) -> Bool {
        guard pointers.lock != nil, word == "escape" else { return false }
        endLock()
        return true
    }

    /// A node left the tree: no press, capture or lock refers to it any more.
    func forgetPointer(_ d: Node) {
        if pointers.held.isEmpty, pointers.lock == nil { return }
        for (id, h) in pointers.held {
            var x = h
            if x.down === d { x.down = nil }
            if x.capture === d { x.capture = nil }
            pointers.held[id] = x
        }
        if pointers.lock === d {
            pointers.lock = nil
            devices.lock(false)
            if !Host.scripted {
                CGAssociateMouseAndMouseCursorPosition(1)
                NSCursor.unhide()
            }
        }
    }

    /// The window of the pointers resigned the key: a captured pointer is cancelled (G7), the
    /// lock ends.
    func windowResigned(_ window: NSWindow) {
        if halted { return }
        let (x, y) = viewportPoint(window.mouseLocationOutsideOfEventStream, in: window)
        for (id, held) in pointers.held {
            var i = PointerInput()
            i.x = x
            i.y = y
            i.id = id
            i.time = Bench.now()
            if let c = held.capture { deliver(nodePath(of: c), "pointercancel", i, button: 0, buttons: 0, clicks: 0, pressure: 0) }
        }
        pointers.held = [:]
        endLock()
    }

    // MARK: The monitor

    /// Install the monitor and the window's resign observer, once, when the host is made.
    func listenForPointers() {
        pointerCalls.host = self
        let mask: NSEvent.EventTypeMask = [
            .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp, .rightMouseDragged,
            .otherMouseDown, .otherMouseUp, .otherMouseDragged, .mouseMoved, .scrollWheel, .magnify, .tabletProximity,
        ]
        pointerMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            guard let self else { return event }
            return self.pointerEvent(event)
        }
        // The resign of the window the pointers are in (the last one a pointer event came in,
        // else the main window): the windows come and go, so the observer takes every window's.
        resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: nil) { [weak self] note in
            guard let self, let window = note.object as? NSWindow, window === (self.pointers.window ?? self.window) else { return }
            self.windowResigned(window)
        }
    }

    /// The wire button of a mouse event (Control with the left button is the secondary).
    static func wireButton(_ event: NSEvent) -> Int {
        switch event.type {
        case .leftMouseDown, .leftMouseUp, .leftMouseDragged:
            return event.modifierFlags.contains(.control) ? 3 : 1
        case .rightMouseDown, .rightMouseUp, .rightMouseDragged:
            return 3
        default:
            switch event.buttonNumber {
            case 3: return 4
            case 4: return 5
            default: return 2
            }
        }
    }

    /// The pointer input of a mouse event: the point, the modifiers, a mouse or a pen (with the tablet's
    /// pressure, tilt, rotation and tangential pressure).
    func pointerInput(_ event: NSEvent, button: Int) -> PointerInput {
        var i = PointerInput()
        (i.x, i.y) = viewportPoint(event.locationInWindow, in: event.window ?? window)
        i.button = button
        i.mods = Host.modBits(event.modifierFlags)
        i.time = event.timestamp
        i.dx = Double(event.deltaX)
        i.dy = Double(event.deltaY)
        var pressing = false
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            i.clicks = event.clickCount
            pressing = true
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            i.clicks = event.clickCount
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            pressing = true
        default:
            break
        }
        let tablet = event.subtype == .tabletPoint
        if tablet || pointers.penNear {
            i.kind = 1
            i.id = 2
        }
        if tablet {
            i.pressure = Double(event.pressure)
            i.tangential = Double(event.tangentialPressure)
            i.tiltX = Double(event.tilt.x)
            i.tiltY = Double(event.tilt.y)
            i.twist = Double(event.rotation)
        } else {
            i.pressure = pressing ? 0.5 : 0
        }
        return i
    }

    /// Whether the view of `node` runs its own tracking loop on a press (a control or text).
    func tracks(_ node: Node?) -> Bool {
        guard let view = node?.control else { return false }
        return view is NSControl || (view as? NSScrollView)?.documentView is NSTextView
    }

    /// One event of the window: its handlers, and whether AppKit also gets it (the event, or nil).
    func pointerEvent(_ event: NSEvent) -> NSEvent? {
        if halted || Host.scripted { return event }
        if event.type == .tabletProximity {
            pointers.penNear = event.isEnteringProximity && (event.pointingDeviceType == .pen || event.pointingDeviceType == .eraser)
            return event
        }
        // A game reads the mouse, with or without a handler on the page (Devices.swift).
        devices.mouse(event)
        // The events of each window, sheet and popover of the host (MS-W2); a window under a
        // sheet takes none (AppKit refuses them too).
        guard pointers.used, let window = event.window, hostsPointer(window), window.attachedSheet == nil else { return event }
        pointers.window = window
        let path = hitPath(event.locationInWindow, in: window)
        switch event.type {
        case .scrollWheel, .magnify:
            return wheelEvent(event, path) ? nil : event
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            let i = pointerInput(event, button: Host.wireButton(event))
            // A press whose release the monitor never saw (a tracking loop took it) ends first.
            if pointers.held[i.id] != nil { abandon(i, path) }
            let r = pointerDown(i, path: path)
            if tracks(path.first) {
                // The tracking loop runs inside this event; the block runs when it ended.
                let id = i.id
                RunLoop.main.perform(inModes: [.default]) { [weak self] in self?.resolveTracking(id) }
            }
            return i.button == 3 && r.prevented ? nil : event
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .mouseMoved:
            pointerMoved(pointerInput(event, button: 0), path: path)
            return event
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            let probe = pointerInput(event, button: Host.wireButton(event))
            let button = pointers.held[probe.id]?.button ?? probe.button
            var i = probe
            i.button = button
            pointerUp(i, path: path)
            return event
        default:
            return event
        }
    }

    /// A wheel turn or a pinch: whether a handler had `|prevent`.
    func wheelEvent(_ event: NSEvent, _ path: [Node]) -> Bool {
        let (x, y) = viewportPoint(event.locationInWindow, in: event.window ?? window)
        var dx = 0.0
        var dy = 0.0
        var zoom = false
        if event.type == .magnify {
            zoom = true
            dy = -Double(event.magnification) * 100
        } else {
            let k = event.hasPreciseScrollingDeltas ? 1.0 : Host.lineHeight
            // AppKit's positive delta scrolls up, the DOM's scrolls down.
            dx = -Double(event.scrollingDeltaX) * k
            dy = -Double(event.scrollingDeltaY) * k
            zoom = event.modifierFlags.contains(.control)
        }
        return wheel(path: path, x: x, y: y, dx: dx, dy: dy, zoom: zoom, mods: Host.modBits(event.modifierFlags)).prevented
    }

    /// A press of pointer `i.id` that never saw its release: it is cancelled.
    func abandon(_ i: PointerInput, _ path: [Node]) {
        pointerCancel(i, path: path)
    }

    /// After a control's tracking loop: the mouse is up, so the release the loop took goes out now, as
    /// the monitor would have sent it (`pointerup`, then the click of the elements around the control).
    func resolveTracking(_ id: Int) {
        guard !halted, let held = pointers.held[id], NSEvent.pressedMouseButtons == 0 else { return }
        let window = pointers.window ?? self.window
        let location = window.mouseLocationOutsideOfEventStream
        var i = PointerInput()
        (i.x, i.y) = viewportPoint(location, in: window)
        i.button = held.button
        i.id = id
        i.kind = id == 2 ? 1 : 0
        i.mods = Host.modBits(NSEvent.modifierFlags)
        i.time = Bench.now()
        i.clicks = 1
        pointerUp(i, path: hitPath(location, in: window))
    }

    /// A button's action (`pressed`): its own `click`. With a press of the mouse on it, the elements
    /// around it get theirs after the release (`pointerUp`); from the keyboard (or the accessibility
    /// API) there is no release to wait for, so the click goes up the path now.
    func buttonClick(_ n: Node) {
        let armed = pointers.held.values.contains { $0.down === n }
        var i = PointerInput()
        if let event = NSApp.currentEvent, event.type == .leftMouseUp || event.type == .leftMouseDown || event.type == .leftMouseDragged {
            i = pointerInput(event, button: 1)
            i.pressure = 0
        } else {
            let b = box(of: n)
            i.kind = 3
            i.x = Double(b.midX)
            i.y = Double(b.midY)
            i.time = Bench.now()
        }
        deliver(armed ? [n] : nodePath(of: n), "click", i, button: 1, buttons: 0, clicks: max(1, i.clicks), pressure: 0)
    }
}
