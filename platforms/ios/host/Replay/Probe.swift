// The probe of the replay app (docs/MOBILE_ANIMATION_DESIGN.md 10.1): the native views and the pixels that are drawn, into the trace
// (Render/Trace.swift). tests/ios/check.py compares them with the oracle.
import QuartzCore
import SwiftUI
import UIKit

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
