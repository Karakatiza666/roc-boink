// Gamepads (core `Controls.pad`) with the framework GameController, and their motors with
// CoreHaptics. Both are loaded when a game starts, so an app without a game does not load them. Their
// objects are read by name (key-value coding and selectors), because the link inputs of a macOS app
// have no stub for the two frameworks. The iOS host compiles this file too.

import Foundation
import BoinkEngine

final class Pads {
    /// A connected controller. `id` is of this connection, `model` of the kind of controller.
    private final class Pad {
        let controller: NSObject
        let id: UInt64
        let model: UInt64
        let family: UInt32
        let motors: Motors?

        init(_ controller: NSObject, id: UInt64) {
            self.controller = controller
            self.id = id
            let category = Pads.value(controller, "productCategory") as? String ?? ""
            let vendor = Pads.value(controller, "vendorName") as? String ?? ""
            model = Pads.hash("\(category)\t\(vendor)")
            family = Pads.family("\(category) \(vendor)")
            motors = (Pads.value(controller, "haptics") as? NSObject).map(Motors.init)
        }
    }

    private var pads: [Pad] = []
    private var lastId: UInt64 = 0
    private var framework: NSObject.Type?

    func begin() {
        dlopen("/System/Library/Frameworks/GameController.framework/GameController", RTLD_LAZY)
        dlopen("/System/Library/Frameworks/CoreHaptics.framework/CoreHaptics", RTLD_LAZY)
        framework = NSClassFromString("GCController") as? NSObject.Type
    }

    func stop() {
        pads = []
        framework = nil
    }

    /// The state of every gamepad, before each frame.
    func send() {
        guard let framework, let list = framework.perform(NSSelectorFromString("controllers"))?.takeUnretainedValue() as? [NSObject] else { return }
        if list.isEmpty && pads.isEmpty { return }
        pads.removeAll { p in !list.contains { $0 === p.controller } }
        for c in list where !pads.contains(where: { $0.controller === c }) {
            lastId += 1
            pads.append(Pad(c, id: lastId))
        }
        let states = pads.compactMap(Pads.state)
        states.withUnsafeBufferPointer { boink_engine_pads($0.baseAddress, UInt32($0.count)) }
    }

    func rumble(_ id: UInt64, low: Float, high: Float, ms: UInt32) {
        pads.first { $0.id == id }?.motors?.play(low: low, high: high, ms: ms)
    }

    /// The buttons of the profile, in the order of the bits of a gamepad in core Controls. A profile has
    /// not all of them.
    private static let buttons = [
        "buttonA", "buttonB", "buttonX", "buttonY", "leftShoulder", "rightShoulder", "leftTrigger", "rightTrigger",
        "buttonOptions", "buttonMenu", "leftThumbstickButton", "rightThumbstickButton",
        "dpad.up", "dpad.down", "dpad.left", "dpad.right", "buttonHome", "touchpadButton",
        "paddleButton1", "paddleButton2", "paddleButton3", "paddleButton4",
    ]

    /// Nil: a controller without the buttons of a gamepad, such as a remote.
    private static func state(_ p: Pad) -> boink_pad? {
        guard let g = value(p.controller, "extendedGamepad") as? NSObject else { return nil }
        var s = boink_pad()
        s.device = p.id
        s.model = p.model
        s.time_ns = UInt64.max  // BOINK_NO_TIME
        s.family = p.family
        s.rumble = p.motors == nil ? 0 : 1
        for (bit, name) in buttons.enumerated() where pressed(g, name) { s.buttons |= 1 << UInt32(bit) }
        // The y of a stick is up in GameController and down here.
        s.left = (number(g, "leftThumbstick.xAxis.value"), -number(g, "leftThumbstick.yAxis.value"))
        s.right = (number(g, "rightThumbstick.xAxis.value"), -number(g, "rightThumbstick.yAxis.value"))
        s.l2 = number(g, "leftTrigger.value")
        s.r2 = number(g, "rightTrigger.value")
        return s
    }

    private static func pressed(_ g: NSObject, _ path: String) -> Bool {
        let parts = path.split(separator: ".").map(String.init)
        var at = g
        for part in parts {
            guard let next = value(at, part) as? NSObject else { return false }
            at = next
        }
        return (at.value(forKey: "pressed") as? NSNumber)?.boolValue ?? false
    }

    private static func number(_ g: NSObject, _ path: String) -> Float {
        (g.value(forKeyPath: path) as? NSNumber)?.floatValue ?? 0
    }

    /// A property that an object may not have.
    static func value(_ o: NSObject, _ name: String) -> Any? {
        o.responds(to: NSSelectorFromString(name)) ? o.value(forKey: name) : nil
    }

    /// `boink_pad.family`.
    static func family(_ name: String) -> UInt32 {
        let n = name.lowercased()
        for (word, family) in [("xbox", 0), ("dualshock", 1), ("dualsense", 1), ("playstation", 1), ("switch", 2), ("joy-con", 2), ("nintendo", 2), ("steam", 3)] as [(String, UInt32)] where n.contains(word) { return family }
        return 4
    }

    /// FNV-1a. `Hasher` gives another value in each process.
    static func hash(_ text: String) -> UInt64 {
        text.utf8.reduce(0xCBF2_9CE4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01B3 }
    }
}

/// The motors of a gamepad: `low` is the one in the left handle, `high` the one in the right handle. A
/// controller without the two, and a phone, get the stronger of both.
final class Motors {
    /// The `GCDeviceHaptics` of a controller. Nil: the motor of the phone.
    private let haptics: NSObject?
    private var engines: [String: NSObject] = [:]
    private var players: [String: NSObject] = [:]
    /// The start of an engine can wait for the controller.
    private static let queue = DispatchQueue(label: "boink.rumble")

    init(_ haptics: NSObject?) { self.haptics = haptics }

    func play(low: Float, high: Float, ms: UInt32) {
        Motors.queue.async { [self] in
            guard let haptics else { return play("phone", max(low, high), ms) }
            let there = haptics.value(forKey: "supportedLocalities") as? Set<String> ?? []
            let left = Motors.locality("GCHapticsLocalityLeftHandle"), right = Motors.locality("GCHapticsLocalityRightHandle")
            if let left, let right, there.contains(left), there.contains(right) {
                play(left, low, ms)
                play(right, high, ms)
            } else if let all = Motors.locality("GCHapticsLocalityDefault") {
                play(all, max(low, high), ms)
            }
        }
    }

    /// The value of a string constant of GameController.
    private static func locality(_ name: String) -> String? {
        guard let p = systemSymbol(name)?.load(as: UnsafeRawPointer?.self) else { return nil }
        return Unmanaged<NSString>.fromOpaque(p).takeUnretainedValue() as String
    }

    private func play(_ place: String, _ strength: Float, _ ms: UInt32) {
        if let old = players.removeValue(forKey: place) { Motors.call(old, "stopAtTime:error:") }
        if strength <= 0 || ms == 0 { return }
        if engines[place] == nil {
            engines[place] = haptics.map { $0.perform(NSSelectorFromString("createEngineWithLocality:"), with: place)?.takeUnretainedValue() as? NSObject } ?? Motors.made("CHHapticEngine", "initAndReturnError:")
            // An idle engine stops, and the next rumble starts it.
            engines[place]?.setValue(true, forKey: "autoShutdownEnabled")
        }
        // The keys and names of an AHAP file.
        let event: [String: Any] = [
            "EventType": "HapticContinuous", "Time": 0, "EventDuration": Double(min(ms, 30_000)) / 1000,
            "EventParameters": [
                ["ParameterID": "HapticIntensity", "ParameterValue": min(strength, 1)],
                ["ParameterID": "HapticSharpness", "ParameterValue": 0.5],
            ],
        ]
        guard let engine = engines[place], Motors.call(engine, "startAndReturnError:"),
            let pattern = Motors.pattern(["Version": 1.0, "Pattern": [["Event": event]]]),
            let player = engine.perform(NSSelectorFromString("createPlayerWithPattern:error:"), with: pattern, with: nil)?.takeUnretainedValue() as? NSObject
        else { return }
        if Motors.call(player, "startAtTime:error:") { players[place] = player }
    }

    private static func pattern(_ description: [String: Any]) -> NSObject? {
        made("CHHapticPattern", "initWithDictionary:error:", description)
    }

    /// A new object of a class of CoreHaptics. Nil: `initializer` failed (a phone has no motor).
    private static func made(_ name: String, _ initializer: String, _ argument: Any? = nil) -> NSObject? {
        guard let type = NSClassFromString(name) as? NSObject.Type,
            let object = type.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue()
        else { return nil }
        // `init` consumes the reference of `alloc` and gives its own.
        return object.perform(NSSelectorFromString(initializer), with: argument, with: nil)?.takeRetainedValue() as? NSObject
    }

    /// A method that answers a BOOL, with no error object: `NAME:error:` at time 0, or `NAME:` with the error.
    @discardableResult
    private static func call(_ o: NSObject, _ name: String) -> Bool {
        let selector = NSSelectorFromString(name)
        guard o.responds(to: selector), let method = o.method(for: selector) else { return false }
        if name.hasSuffix("AtTime:error:") {
            typealias AtTime = @convention(c) (AnyObject, Selector, Double, UnsafeMutableRawPointer?) -> Bool
            return unsafeBitCast(method, to: AtTime.self)(o, selector, 0, nil)
        }
        typealias Plain = @convention(c) (AnyObject, Selector, UnsafeMutableRawPointer?) -> Bool
        return unsafeBitCast(method, to: Plain.self)(o, selector, nil)
    }
}
