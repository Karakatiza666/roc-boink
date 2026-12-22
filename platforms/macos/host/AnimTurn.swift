// The turn of a play (AN13, defect D3), and the repeat count of a loop (K5): where a new play goes on when it takes over from a running
// one of the other side (an outro over an intro, a revival over an outro). Pure arithmetic with no
// AppKit, so swiftc tests it on Linux (tests/macos/anim_turn). The Zig twin is `turn` in
// platforms/macos/engine/anim_eval.zig.
import Foundation

/// The timing of a play: a cubic Bezier (nil: linear) or a spring (mass, stiffness, damping),
/// and the play's duration in seconds (the spring's settling time).
struct AnimCurve {
    var bezier: [Double]?
    var spring: [Double]?
    var duration: Double

    /// The eased progress at linear progress `p`: the Bezier, or the spring's displacement.
    func ease(_ p: Double) -> Double {
        if let sp = spring { return AnimTurn.springAt(sp, p * duration) }
        if let b = bezier { return AnimTurn.bezier(b, p) }
        return p
    }
}

enum AnimTurn {
    /// The `repeatCount` of a loop (K5, `play:`) of `passes` passes (0: forever, `.infinity`). With
    /// `autoreverses` (`alternate`) a count of Core Animation is a pass and its pass back, so it is
    /// half the passes. The Zig twin is `repeatCount` in platforms/macos/engine/anim_eval.zig.
    static func repeatCount(passes: Int, alternate: Bool) -> Float {
        if passes == 0 { return .infinity }
        var count = Float(passes)
        if alternate { count /= 2 }  // (play-repeat-mutant)
        return count
    }

    /// The displacement of a spring from rest at `t` seconds (`CASpringAnimation`, no velocity).
    static func springAt(_ sp: [Double], _ t: Double) -> Double {
        if t <= 0 { return 0 }
        let w0 = (sp[1] / sp[0]).squareRoot()
        let zeta = sp[2] / (2 * (sp[1] * sp[0]).squareRoot())
        if zeta < 1 - 1e-9 {
            let wd = w0 * (1 - zeta * zeta).squareRoot()
            return 1 - exp(-zeta * w0 * t) * (cos(wd * t) + zeta * w0 / wd * sin(wd * t))
        }
        if zeta <= 1 + 1e-9 { return 1 - exp(-w0 * t) * (1 + w0 * t) }
        let r = w0 * (zeta * zeta - 1).squareRoot()
        let r1 = -zeta * w0 + r, r2 = -zeta * w0 - r
        return 1 + r2 / (r1 - r2) * exp(r1 * t) - r1 / (r1 - r2) * exp(r2 * t)
    }

    /// The cubic Bezier timing curve through (0,0), (x1,y1), (x2,y2), (1,1): `y` where `x` is `x`.
    static func bezier(_ b: [Double], _ x: Double) -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        let cx = 3 * b[0], bx = 3 * (b[2] - b[0]) - cx, ax = 1 - cx - bx
        let cy = 3 * b[1], by = 3 * (b[3] - b[1]) - cy, ay = 1 - cy - by
        func at(_ a: Double, _ b: Double, _ c: Double, _ s: Double) -> Double { ((a * s + b) * s + c) * s }
        var lo = 0.0, hi = 1.0, s = x
        for _ in 0..<60 {
            let v = at(ax, bx, cx, s)
            if abs(v - x) < 1e-12 { break }
            if v < x { lo = s } else { hi = s }
            s = (lo + hi) / 2
        }
        return at(ay, by, cy, s)
    }

    /// The linear progress of `to` from which it draws what `from` draws at linear progress `p`:
    /// an intro is at position `e` of the frames and an outro at `1 - e`, so the turn keeps the
    /// position when `to.ease(p0) = 1 - from.ease(p)`. For a symmetric easing this is `1 - p`.
    /// The first such progress; a curve that never reaches it (a spring that has not settled, or
    /// is past its target) gives its nearest sample.
    static func turn(_ from: AnimCurve, _ p: Double, _ to: AnimCurve) -> Double {
        let want = 1 - from.ease(p)
        if to.spring == nil && to.bezier == nil { return min(max(want, 0), 1) }
        let n = 128.0
        var prev = to.ease(0)
        if abs(prev - want) < 1e-9 { return 0 }
        var best = 0.0, bestErr = Double.infinity
        for i in 1...Int(n) {
            let q = Double(i) / n
            let e = to.ease(q)
            if (prev - want) * (e - want) <= 0 {
                var lo = q - 1 / n, hi = q
                for _ in 0..<50 {
                    let mid = (lo + hi) / 2
                    if (to.ease(lo) - want) * (to.ease(mid) - want) <= 0 { hi = mid } else { lo = mid }
                }
                let r = (lo + hi) / 2
                return r > 1 - 1e-7 ? 1 : r
            }
            if abs(e - want) < bestErr { bestErr = abs(e - want); best = q }
            prev = e
        }
        return best
    }
}
