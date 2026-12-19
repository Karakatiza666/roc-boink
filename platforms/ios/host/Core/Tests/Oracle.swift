// The oracle of the tests: the curves and the track sum of hostlib/anim/curve.zig and tests/mobile/anim/vectors.py, in Swift.
// The hosts do not have this code: SwiftUI and Compose play the curves. Only the tests compare with it.
import Foundation

enum Oracle {
    static func springAt(_ m: Double, _ k: Double, _ c: Double, _ t: Double) -> Double {
        if t <= 0 { return 0 }
        let w0 = (k / m).squareRoot()
        let zeta = c / (2 * (k * m).squareRoot())
        if zeta < 1 - 1e-9 {
            let wd = w0 * (1 - zeta * zeta).squareRoot()
            return 1 - exp(-zeta * w0 * t) * (cos(wd * t) + zeta * w0 / wd * sin(wd * t))
        }
        if zeta <= 1 + 1e-9 { return 1 - exp(-w0 * t) * (1 + w0 * t) }
        let r = w0 * (zeta * zeta - 1).squareRoot()
        let r1 = -zeta * w0 + r
        let r2 = -zeta * w0 - r
        let a = r2 / (r1 - r2)
        let b = -r1 / (r1 - r2)
        return 1 + a * exp(r1 * t) + b * exp(r2 * t)
    }

    static func bezier(_ b: (Double, Double, Double, Double), _ x: Double) -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        let cx = 3 * b.0, bx = 3 * (b.2 - b.0) - cx, ax = 1 - cx - bx
        let cy = 3 * b.1, by = 3 * (b.3 - b.1) - cy, ay = 1 - cy - by
        func at(_ a: Double, _ b: Double, _ c: Double, _ s: Double) -> Double { ((a * s + b) * s + c) * s }
        var s = x
        for _ in 0..<8 {
            let err = at(ax, bx, cx, s) - x
            if abs(err) < 1e-9 { return at(ay, by, cy, s) }
            let d = (3 * ax * s + 2 * bx) * s + cx
            if abs(d) < 1e-9 { break }
            s -= err / d
        }
        var lo = 0.0, hi = 1.0
        s = x
        for _ in 0..<60 {
            let v = at(ax, bx, cx, s)
            if abs(v - x) < 1e-9 { break }
            if v < x { lo = s } else { hi = s }
            s = (lo + hi) / 2
        }
        return at(ay, by, cy, s)
    }

    /// The progress of a play `t` ms after its delay.
    static func progress(_ timing: Timing, duration: Double, _ t: Double) -> Double {
        if t >= duration { return 1 }
        if !(t > 0) { return 0 }
        switch timing {
        case .spring(let m, let k, let c): return springAt(m, k, c, t / 1000)
        case .bezier(let a, let b, let c, let d): return bezier((a, b, c, d), t / duration)
        }
    }

    /// The fields `ms` after the begin: an enter goes from frame 0% to 100%, an exit the other way.
    static func valuesAt(_ s: AnimSpec, out: Bool, _ ms: Double) -> [Double] {
        let e = progress(s.timing, duration: s.durationMs, ms - s.delayMs)
        return Anim.sampleAll(s.frames, pos: out ? 1 - e : e)
    }
}
