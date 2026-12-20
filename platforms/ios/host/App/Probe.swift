// The probe of the replay app (docs/MOBILE_ANIMATION_DESIGN.md 10.1): the progress that SwiftUI gives to an `Animatable` modifier in the
// transaction of each play, with a time stamp, and the pixels that are drawn. tests/ios/check.py compares them with the oracle.
import QuartzCore
import SwiftUI
import UIKit

/// The events of one case, one JSON object for each line. SwiftUI can give a progress on another thread, so a lock guards the lines.
final class Trace: @unchecked Sendable {
    static let shared = Trace()
    private let lock = NSLock()
    private var lines: [String] = []

    /// Milliseconds of the clock of the frames.
    static func now() -> Double { CACurrentMediaTime() * 1000 }

    static func num(_ x: Double) -> String { x.isFinite ? String(format: "%.5f", x) : "\"\(x)\"" }
    static func list(_ v: [Double]) -> String { "[" + v.map(num).joined(separator: ",") + "]" }

    func add(_ ev: String, _ fields: String = "", at t: Double = Trace.now()) {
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
        if let layer {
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

@MainActor func screenWindow() -> UIWindow? { UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.windows.first }).first }

/// The UIKit views that SwiftUI makes for `progress`, one line for each change: ["spin", 1 when it turns] and ["bar", its value].
@MainActor final class Natives {
    private var last = ""

    func log() {
        guard let window = screenWindow() else { return }
        var seen: [String] = []
        func walk(_ v: UIView) {
            if let s = v as? UIActivityIndicatorView { seen.append("[\"spin\",\(s.isAnimating ? 1 : 0)]") }
            if let b = v as? UIProgressView { seen.append("[\"bar\",\(Trace.num(Double(b.progress)))]") }
            for k in v.subviews { walk(k) }
        }
        walk(window)
        let now = "[" + seen.joined(separator: ",") + "]"
        if now != last { Trace.shared.add("native", "\"views\":\(now)") }
        last = now
    }
}

/// What is drawn now: for each of red, green and blue text on white, the strongest pixel (its opacity) and the box of the text.
@MainActor enum Pixels {
    static func log() {
        guard let window = screenWindow() else { return }
        let t = Trace.now()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
        }
        guard let cg = image.cgImage else { return }
        let w = cg.width, h = cg.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        px.withUnsafeMutableBytes { p in
            let ctx = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            ctx?.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        var fields = "\"took\":\(Trace.num(Trace.now() - t))"
        for (c, name) in ["red", "green", "blue"].enumerated() {
            func strength(_ i: Int) -> Int { Int(px[i + c]) - Int(max(px[i + (c + 1) % 3], px[i + (c + 2) % 3])) }
            var top = 0
            for i in stride(from: 0, to: px.count, by: 4) { top = max(top, strength(i)) }
            var box = [Int.max, Int.max, -1, -1]
            if top > 8 {
                for y in 0..<h {
                    for x in 0..<w where strength((y * w + x) * 4) * 2 > top { box = [min(box[0], x), min(box[1], y), max(box[2], x), max(box[3], y)] }
                }
            }
            fields += ",\"\(name)\":" + (box[2] < 0 ? "null" : "[\(Trace.num(Double(top) / 255)),\(box.map(String.init).joined(separator: ","))]")
        }
        Trace.shared.add("pixels", fields, at: t)
    }
}
