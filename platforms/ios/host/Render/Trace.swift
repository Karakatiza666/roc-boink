// The trace of the replay app (docs/MOBILE_ANIMATION_DESIGN.md 10.1): the progress that SwiftUI gives to an `Animatable` modifier in the
// transaction of each play, with a time stamp. tests/ios/check.py compares it with the oracle. The live app turns it off (`Trace.on`).
import QuartzCore
import SwiftUI

/// The events of one case, one JSON object for each line. SwiftUI can give a progress on another thread, so a lock guards the lines.
final class Trace: @unchecked Sendable {
    static let shared = Trace()
    /// Off in the live app: no line is kept and no layer has a probe.
    static var on = true
    private let lock = NSLock()
    private var lines: [String] = []

    /// Milliseconds of the clock of the frames.
    static func now() -> Double { CACurrentMediaTime() * 1000 }

    static func num(_ x: Double) -> String { x.isFinite ? String(format: "%.5f", x) : "\"\(x)\"" }
    static func list(_ v: [Double]) -> String { "[" + v.map(num).joined(separator: ",") + "]" }

    func add(_ ev: String, _ fields: String = "", at t: Double = Trace.now()) {
        guard Trace.on else { return }
        lock.lock()
        lines.append("{\"ev\":\"\(ev)\",\"t\":\(Trace.num(t))" + (fields.isEmpty ? "" : "," + fields) + "}")
        lock.unlock()
    }

    func take() -> String {
        lock.lock()
        defer { lines = []; lock.unlock() }
        return lines.map { $0 + "\n" }.joined()
    }
}

/// The eight numbers of a pose as one animatable value.
struct Eight: VectorArithmetic {
    var v: [Double]
    static let zero = Eight(v: [Double](repeating: 0, count: 8))
    static func + (a: Eight, b: Eight) -> Eight { Eight(v: (0..<8).map { a.v[$0] + b.v[$0] }) }
    static func - (a: Eight, b: Eight) -> Eight { Eight(v: (0..<8).map { a.v[$0] - b.v[$0] }) }
    mutating func scale(by k: Double) { for i in 0..<8 { v[i] *= k } }
    var magnitudeSquared: Double { v.reduce(0) { $0 + $1 * $1 } }
}

/// Logs the progress of an enter or exit layer for each frame. It draws nothing, but its body must use the progress:
/// SwiftUI does not ask for the body of a modifier that gives its content as it is.
struct ProgressProbe: ViewModifier, Animatable {
    var p: Double
    let layer: LayerModel
    var animatableData: Double {
        get { p }
        set { p = newValue }
    }

    func body(content: Content) -> some View {
        Trace.shared.add("frame", "\"node\":\(layer.node.id),\"gen\":\(layer.node.generation),\"layer\":\"\(layer.kind.rawValue)\",\"p\":\(Trace.num(p))")
        return content.opacity(p.isNaN ? 0 : 1)
    }
}

/// The same for the eight numbers of a pose.
struct PoseProbe: ViewModifier, Animatable {
    var pose: Eight
    let layer: LayerModel
    var animatableData: Eight {
        get { pose }
        set { pose = newValue }
    }

    func body(content: Content) -> some View {
        Trace.shared.add("frame", "\"node\":\(layer.node.id),\"gen\":\(layer.node.generation),\"layer\":\"pose\",\"v\":\(Trace.list(pose.v))")
        return content.opacity(pose.v[0].isNaN ? 0 : 1)
    }
}

/// The probe of one layer. It gets the value that the drawing modifiers get.
struct LayerProbe: ViewModifier {
    let layer: LayerModel?
    var p = 1.0
    var pose = Field.own
    func body(content: Content) -> some View {
        if let layer, Trace.on {
            if layer.kind == .pose {
                content.modifier(PoseProbe(pose: Eight(v: pose), layer: layer))
            } else {
                content.modifier(ProgressProbe(p: p, layer: layer))
            }
        } else {
            content
        }
    }
}

