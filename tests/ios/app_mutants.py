#!/usr/bin/env python3
"""Test of the test for the SwiftUI player (docs/MOBILE_ANIMATION_DESIGN.md 10, "Player, iOS"): each mutant must fail tests/ios/check.py.
Usage, with a booted simulator: scripts/ios.sh mutants OUT. A mutant is applied to a copy of platforms/ios/host in .tmp/ios/mutant; the tree is not changed."""
import os
import shutil
import subprocess
import sys

# name, cases, (file, old text, new text)...
MUTANTS = [
    ("easing dropped", "enter,exit_mid", ("App/Player.swift", "base = .timingCurve(a, b, c, d, duration: play.spec.durationMs / 1000)", "_ = (a, b, c, d); base = .linear(duration: play.spec.durationMs / 1000)")),
    ("spring damping times 2", "spring", ("App/Player.swift", "damping: c, initialVelocity", "damping: c * 2, initialVelocity")),
    ("the completion without the token: a revived block gives its left", "revive_mid",
     ("Core/Registry.swift", "guard tokens[block] != nil else { return false }\n        tokens[block] = nil\n        waits[block] = nil", "guard tokens[block] != nil else { return false }\n        if true { return true }\n        waits[block] = nil")),
    ("the guard timer always fires", "enter", ("Core/Animator.swift", "public static let guardMs = 1_000.0", "public static let guardMs = -100.0")),
    ("a play replaces the one before", "revive_mid,pose_mid", ("App/Player.swift", "        let run = { [weak self] in\n", "        let run = { [weak self] in\n            var t = Transaction(animation: nil)\n            t.disablesAnimations = true\n            withTransaction(t) { if play.layer == .exit, play.dir == .up { layer?.p = 0.001 } else if play.layer == .pose { layer?.pose[2] += 0.001 } }\n            withAnimation(.linear(duration: 0.001)) { layer?.p += 0.0001 }\n")),
    ("the enter starts at each onAppear", "remount", ("App/Player.swift", "        let plays = first\n        first = []\n", "        let plays = first\n        if !plays.isEmpty { enter?.p = 0 }\n")),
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
