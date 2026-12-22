#!/usr/bin/env python3
"""Test of the test for the SwiftUI player (docs/MOBILE_ANIMATION_DESIGN.md 10, "Player, iOS"): each mutant must fail tests/ios/check.py.
Usage, with a booted simulator: scripts/ios.sh mutants OUT. A mutant is applied to a copy of platforms/ios/host in .tmp/ios/mutant; the tree is not changed."""
import os
import shutil
import subprocess
import sys

RESTART = '''private struct From<V: VectorArithmetic>: AnimationStateKey {
    static var defaultValue: (at: Double, v: V) { (0, .zero) }
}

private struct Restart: CustomAnimation {
    let n: [Double]
    let seconds: Double
    func animate<V: VectorArithmetic>(value: V, time: TimeInterval, context: inout AnimationContext<V>) -> V? {
        let (at, from) = context.state[From<V>.self]
        guard time - at < seconds else { return nil }
        let curve = UnitCurve.bezier(startControlPoint: UnitPoint(x: n[0], y: n[1]), endControlPoint: UnitPoint(x: n[2], y: n[3]))
        var way = value - from
        way.scale(by: curve.value(at: max(0, time - at) / seconds))
        return from + way
    }

    func shouldMerge<V: VectorArithmetic>(previous: Animation, value: V, time: TimeInterval, context: inout AnimationContext<V>) -> Bool {
        context.state[From<V>.self] = (time, previous.animate(value: value, time: time, context: &context) ?? value)
        return true
    }
}

'''

# name, cases, (file, old text, new text)...
MUTANTS = [
    ("easing dropped", "enter,exit_mid", ("Render/Player.swift", "base = .timingCurve(a, b, c, d, duration: play.spec.durationMs / 1000)", "_ = (a, b, c, d); base = .linear(duration: play.spec.durationMs / 1000)")),
    ("spring damping times 2", "spring", ("Render/Player.swift", "damping: c, initialVelocity", "damping: c * 2, initialVelocity")),
    ("the completion without the token: a revived block gives its left", "revive_mid",
     ("Core/Registry.swift", "guard tokens[block] != nil else { return false }\n        tokens[block] = nil\n        waits[block] = nil", "guard tokens[block] != nil else { return false }\n        if true { return true }\n        waits[block] = nil")),
    ("the guard timer always fires", "enter", ("Core/Animator.swift", "public static let guardMs = 1_000.0", "public static let guardMs = -100.0")),
    # A new play that SwiftUI merges with the old one: it starts again from the drawn value. A curve needs its own animation for it.
    ("a play replaces the one before", "revive_mid,pose_mid",
     ("Render/Player.swift", "base = .timingCurve(a, b, c, d, duration: play.spec.durationMs / 1000)", "base = Animation(Restart(n: [a, b, c, d], seconds: play.spec.durationMs / 1000))"),
     ("Render/Player.swift", "extension Trace {\n    /// A play starts", RESTART + "extension Trace {\n    /// A play starts")),
    ("a spring takes over the one before", "revive_spring,pose_spring",
     ("Render/Player.swift", "base = .interpolatingSpring(mass: m, stiffness: k, damping: c, initialVelocity: 0)", "base = Animation.spring(Spring(mass: m, stiffness: k, damping: c))")),
    ("an open layer at rest keeps its frame at 100 %", "own_rest,still", ("Render/Player.swift", "let rests = layer.playing.isEmpty && ", "let rests = layer.playing.isEmpty && node.layers.enter == 2 && ")),
    ("the enter starts at each onAppear", "remount", ("Render/Player.swift", "        let plays = first\n        first = []\n", "        let plays = first\n        if !plays.isEmpty { set { $0.enter = 0 } }\n")),
    ("a busy progress is a bar", "progress", ("Render/Views.swift", 'if node.attrs["indeterminate"] != nil', 'if node.attrs["busy"] != nil')),
    ("the bar ignores its max", "progress", ("Render/Views.swift", 'of: node.attrs["max"]', 'of: nil')),
    ("a play: is not drawn", "loop", ("Render/Views.swift", ".modifier(PlayPart(there: node.plays,", ".modifier(PlayPart(there: false,")),
    ("a play: with an end does not end", "loop", ("Render/Player.swift", "if play.endsAfterMs.isFinite { after(", "if false { after(")),
]


def main():
    out, bad = sys.argv[1], 0
    work = ".tmp/ios/mutant"
    os.makedirs(out, exist_ok=True)
    lines = []
    for i, (name, cases, *edits) in enumerate(MUTANTS):
        shutil.rmtree(work, ignore_errors=True)
        shutil.copytree("platforms/ios/host", work)
        for f, old, new in edits:
            with open(f"{work}/{f}", encoding="utf-8") as h:
                text = h.read()
            if text.count(old) != 1:
                sys.exit(f"mutant {name}: {f} has the text {text.count(old)} times")
            with open(f"{work}/{f}", "w", encoding="utf-8") as h:
                h.write(text.replace(old, new))
        app = f"{work}/BoinkReplay.app"
        log = f"{out}/{i}"
        os.makedirs(log, exist_ok=True)
        if subprocess.run(["scripts/ios.sh", "app", work, app], capture_output=False).returncode != 0:
            lines.append(f"INVALID  {name}: it does not build")
            bad += 1
            continue
        subprocess.run(["xcrun", "simctl", "install", "booted", app], check=True)
        subprocess.run(["scripts/ios.sh", "play", log, "full", cases, "--motion", "full"], check=True)
        r = subprocess.run([sys.executable, "-I", "tests/ios/check.py", f"{log}/traces"], capture_output=True, text=True)
        why = [x for x in r.stdout.splitlines() if x.startswith("FAIL")]
        killed = r.returncode == 1 and why and not any("no trace" in x or "has no answer" in x for x in why)
        lines.append(f"{'killed  ' if killed else 'SURVIVED'} {name}: {why[0] if why else r.stdout[-400:]}")
        bad += not killed
    print("\n".join(lines))
    with open(f"{out}/mutants.txt", "w", encoding="utf-8") as h:
        h.write("\n".join(lines) + "\n")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
