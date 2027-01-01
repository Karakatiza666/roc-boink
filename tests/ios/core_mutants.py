#!/usr/bin/env python3
"""Test of the test for `ios-core-test`: each mutant of the Swift core must make the step fail.
Usage (repository root): python3 -I tests/ios/core_mutants.py LIB   (LIB: libboink_anim.a of the host)
A mutant is applied to a copy of platforms/ios/host/Core in .tmp/ios-core-mutants; the tree is not changed."""
import os, shutil, subprocess, sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import mutant

CORE = "platforms/ios/host/Core"
# (name, file, old text, new text)
MUTANTS = [
    ("sample: the wrong neighbour", "Anim.swift", "let a = frames[k], b = frames[k + 1]", "let a = frames[max(k - 1, 0)], b = frames[k + 1]"),
    ("plan: the word screen goes to the parser", "Plan.swift", "n.attr(\"data-boink-out\") == Plan.screenWord", "false"),
    ("registry: the background does not end items", "Registry.swift", "for b in waits.keys { waits[b] = [] }\n        queueReady()", "queueReady()"),
    ("sample: no interpolation", "Anim.swift", "return a.v[prop] + (b.v[prop] - a.v[prop]) * (pos - a.t) / (b.t - a.t)", "return a.v[prop]"),
    ("plan: LEAVE marks not sent", "Plan.swift", "case .leave(let block, let range):\n            let ms", "case .leave(let block, let range):\n            if true { return [] }\n            let ms"),
    ("plan: a nested mark without global plays", "Plan.swift", "if n.block == block || spec.global {", "if true {"),
    ("plan: stagger index not reset for a new record (enters count exits)", "Plan.swift", [("var seen: [[UInt8]: Int] = [:]", "var seen = Plan.leak"), ("seen[k] = i + 1", "seen[k] = i + 1; Plan.leak = seen"), ("public static let staggerSteps = 20", "public static let staggerSteps = 20\n    nonisolated(unsafe) static var leak: [[UInt8]: Int] = [:]")], None),
    ("plan: stagger has no cap", "Plan.swift", "Double(min(i, Plan.staggerSteps))", "Double(i)"),
    ("plan: a revive has the delay", "Plan.swift", "p.text, p.spec, delay: 0)", "p.text, p.spec, delay: p.delayMs)"),
    ("plan: a pose with the same numbers plays", "Plan.swift", "if mask == 0 { return nil }", ""),
    ("plan: the limit is not applied", "Plan.swift", "if count >= Plan.batchLimit { jump = true } else { count += 1 }", "count += 1"),
    ("registry: left at the first end", "Registry.swift", "for b in waits.keys { waits[b]!.remove(id) }", "for b in waits.keys { waits[b] = [] }"),
    ("registry: an old token is accepted", "Registry.swift", "guard tokens[t.block] == t.token else { return false }\n        tokens[t.block] = nil", "guard tokens[t.block] != nil else { return false }\n        tokens[t.block] = nil"),
    ("registry: a revive turns the inner block", "Animator.swift", "let plays = plan.plan(e, mirror, turn: t, leaveOf: registry.leaveStarted, leaving: registry.isLeaving)\n", "let plays = plan.plan(e, mirror, turn: t, leaveOf: { _ in self.registry.allStarted() }, leaving: registry.isLeaving)\n"),
    ("registry: a removed node stays in the wait list", "Registry.swift", "for id in active.filter({ $0.value.node == node }).keys.sorted() {\n            host?.stop(id)\n            ended(id)\n        }", ""),
    ("registry: a revive keeps the token", "Registry.swift", "guard tokens[block] != nil else { return false }\n        tokens[block] = nil", "guard tokens[block] != nil else { return false }"),
    ("registry: the cut does nothing", "Registry.swift", "guard tokens[t.block] == t.token else { return false }\n        for id", "guard tokens[t.block] == t.token else { return false }\n        if true { return true }\n        for id"),
    ("registry: a turn is queued inside the batch", "Registry.swift", "public func begin() { holding = true }", "public func begin() {}"),
    ("animator: no guard line", "Animator.swift", "guardLines.append(", "_ = ("),
    ("mirror: REVIVE does not leave the leaving list", "Mirror.swift", "s.leaving.remove(at: at0)", ""),
    ("mirror: the first generation is reused", "Mirror.swift", "s.generations += 1\n                    s.nodes[h]", "s.nodes[h]"),
    # play: (docs/KEYFRAMES_DESIGN.md, row K3)
    ("play: an exit waits for a play", "Registry.swift", "where a.layer == .exit && a.dir == .down && subtree", "where (a.layer == .exit && a.dir == .down || a.layer == .play) && subtree"),
    ("play: no stop at REMOVE", "Registry.swift", "active.filter({ $0.value.node == node })", "active.filter({ $0.value.node == node && $0.value.layer != .play })"),
    ("play: reduced motion ignored", "Animator.swift", [("plan.background || (plan.reducedMotion && !spec.always) }", "plan.background }"), ("if newValue { registry.stopPlays() } else", "if newValue {} else")], None),
    ("play: a delay in each pass", "Anim.swift", "let t = ms - delay\n", "let t = ms - delay * (1 + (ms / (durationMs + delay)).rounded(.down))\n"),
    ("play: a pass back not counted", "Anim.swift", "durationMs * Double(repeatCount) }", "durationMs * Double(repeatCount) * (alternate ? 2 : 1) }"),
    ("play: a start again at REVIVE", "Animator.swift", "case .revive(let block, _):\n                // The plan", "case .revive(let block, let range):\n                plays(range.compactMap { k in mirror.live(k)?.attr(\"data-boink-play\").map { PlayMark(node: k, text: $0) } }, turn: t)\n                // The plan"),
    ("play: no start after the background", "Animator.swift", "plan.background = false\n        again(turn: turn)", "plan.background = false"),
]


def test(lib, m):
    work = ".tmp/ios-core-mutants"
    shutil.rmtree(work, ignore_errors=True)
    shutil.copytree(CORE, work + "/Core")
    if m:
        _, f, old, new = m
        edits = [(f if len(e) == 2 else e[0], *e[-2:]) for e in old] if isinstance(old, list) else [(f, old, new)]
        for g, o, n in edits:
            # The first place only: some of the texts are there more than once.
            with open(f"{work}/Core/{g}") as h:
                text = h.read()
            if o not in text or o == n:
                raise mutant.NotApplied(f"{g}: {o[:80]!r}")
            with open(f"{work}/Core/{g}", "w") as h:
                h.write(text.replace(o, n, 1))
        if isinstance(new, str) and "allStarted" in new:
            mutant.edit_file(f"{work}/Core/Registry.swift", "    public func isLeaving", "    public func allStarted() -> [Play] { started.values.flatMap { $0 } }\n    public func isLeaving")
    srcs = sorted(f"{d}/{n}" for d in (work + "/Core", work + "/Core/Tests") for n in os.listdir(d) if n.endswith(".swift"))
    code, out = mutant.run(["swiftc", "-swift-version", "6", "-Onone", "-import-objc-header", "hostlib/anim/boink_anim.h", *srcs, lib, "-lm", "-o", work + "/t"], 600)
    if code != 0:
        return mutant.TIMEOUT if code is None else mutant.COMPILE, out
    code, out = mutant.run([work + "/t"], 120)
    return mutant.TIMEOUT if code is None else mutant.PASSED if code == 0 else mutant.FAILED, out


def main():
    lib = os.path.abspath(sys.argv[1])
    # The tests read these files. scripts/ios-core.sh makes them too.
    shutil.rmtree(".tmp/ios-core/cases", ignore_errors=True)
    subprocess.run([sys.executable, "-I", "tests/ios/cases.py", ".tmp/ios-core/cases"], check=True)
    code = mutant.check("the Swift core", MUTANTS, lambda m, _: test(lib, m))
    shutil.rmtree(".tmp/ios-core-mutants", ignore_errors=True)
    return code


if __name__ == "__main__":
    sys.exit(main())
