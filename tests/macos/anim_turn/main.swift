// The test of platforms/macos/host/AnimTurn.swift (AN13, K5), for swiftc on Linux: scripts/macos-anim-turn.sh.
// The turn keeps the drawn position for OutCubic, a spring, and keyframes (the position of any frames).
import Foundation

nonisolated(unsafe) var failed = 0
func check(_ ok: Bool, _ what: String) {
    if !ok { failed += 1; print("FAIL: \(what)") }
}
func near(_ a: Double, _ b: Double, _ tol: Double, _ what: String) { check(abs(a - b) <= tol, "\(what): \(a) vs \(b)") }

let cubic = AnimCurve(bezier: [0.215, 0.61, 0.355, 1], spring: nil, duration: 0.2)
let spring = AnimCurve(bezier: nil, spring: [1, 100, 15], duration: 1.9)
let linear = AnimCurve(bezier: nil, spring: nil, duration: 0.2)
// Three frames 0 -> 0.8 -> 1 (opacity), the position of the player: intro at `e`, outro at `1 - e`.
func keys(_ pos: Double) -> Double { pos < 0.5 ? 0.8 * pos / 0.5 : 0.8 + 0.2 * (pos - 0.5) / 0.5 }

for c in [cubic, spring] {
    for p in [0.05, 0.25, 0.5, 0.8] {
        // An intro at p, then an outro from its turn: the position is e(p), then 1 - e(p0).
        let q = AnimTurn.turn(c, p, c)
        let tol = c.ease(p) > 1 ? 0.05 : 1e-6
        near(c.ease(p), 1 - c.ease(q), tol, "intro to outro at \(p)")
        near(keys(c.ease(p)), keys(1 - c.ease(q)), tol, "three frames at \(p)")
        // An outro at p, then an intro from its turn.
        near(1 - c.ease(p), c.ease(AnimTurn.turn(c, p, c)), tol, "outro to intro at \(p)")
    }
}
// OutCubic at 25 %: the old rule `1 - p` jumps.
check(abs(cubic.ease(0.25) - (1 - cubic.ease(0.75))) > 0.3, "the old rule jumps for a Bezier out-curve")
// Different curves for in: and out:.
near(cubic.ease(0.25), 1 - linear.ease(AnimTurn.turn(cubic, 0.25, linear)), 1e-9, "cubic then linear")
near(1 - linear.ease(0.25), cubic.ease(AnimTurn.turn(linear, 0.25, cubic)), 1e-6, "linear then cubic")
// A chain of three turns.
var p = 0.25
for i in 0..<3 {
    let q = AnimTurn.turn(cubic, p, cubic)
    near(cubic.ease(p), 1 - cubic.ease(q), 1e-6, "turn \(i + 1)")
    p = min(q + 0.1, 1)
}
// A symmetric easing keeps `1 - p`; the ends stay the ends.
near(AnimTurn.turn(linear, 0.25, linear), 0.75, 1e-12, "linear")
check(AnimTurn.turn(cubic, 1, cubic) == 0, "end to start")
check(AnimTurn.turn(cubic, 0, cubic) == 1, "start to end")
// The Zig test host's numbers for the spring spec (examples/macos/spring/specs/spring.scm): 200 ms in
// is 0.7 of the way, the outro from there starts at 0.3.
near(AnimTurn.springAt([1, 100, 15], 0.2), 0.7, 1e-3, "spring at 200 ms")
// K5: the repeat count of a loop. With `autoreverses` a count is a pass and its pass back.
check(AnimTurn.repeatCount(passes: 3, alternate: false) == 3, "3 passes")
check(AnimTurn.repeatCount(passes: 2, alternate: true) == 1, "2 passes, alternate: one count")
check(AnimTurn.repeatCount(passes: 3, alternate: true) == 1.5, "3 passes, alternate: 1.5 counts")
check(AnimTurn.repeatCount(passes: 0, alternate: true) == .infinity, "forever")
if failed > 0 { print("anim_turn: \(failed) failed"); exit(1) }
print("anim_turn: ok")
