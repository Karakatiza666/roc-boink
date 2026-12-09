#!/usr/bin/env python3
"""The AppKit counters of `expect-appkit` are the same on the Mac runner and in the spec package.

  scripts/macos-counters-check.py

packages/spec/Step.roc `appkit_counters` lists the counters a spec may name; the Mac runner reads
the ones in platforms/macos/host/test/Steps.swift `appkitCounters` and refuses any other as a step
it does not read. Both hosts count `ops` and `handler` outside that list, so they are not in the
Swift one. A counter in one list and not the other fails here, on Linux, before a Mac run (the
MAA2 Mac run 48275129104 refused twelve counters that only Step.roc had). The check then runs
again with one Swift name dropped, and that mutant must fail. A step of scripts/ci.sh
(macos-artifacts).
"""
import re
import sys

ROC = "packages/spec/Step.roc"
SWIFT = "platforms/macos/host/test/Steps.swift"
BOTH_HOSTS = {"ops", "handler"}


def names(path, pattern):
    text = open(path, encoding="utf-8").read()
    m = re.search(pattern, text)
    if not m:
        sys.exit(f"macos-counters-check: no counter list in {path}")
    return re.findall(r'"([A-Za-z]+)"', m.group(1))


def diff(roc, swift):
    want = [n for n in roc if n not in BOTH_HOSTS]
    out = []
    for n in sorted(set(want) - set(swift)):
        out.append(f"{n}: in {ROC} appkit_counters, not in {SWIFT} appkitCounters")
    for n in sorted(set(swift) - set(want)):
        out.append(f"{n}: in {SWIFT} appkitCounters, not in {ROC} appkit_counters")
    return out


def main():
    roc = names(ROC, r"appkit_counters\s*=\s*\[([^\]]*)\]")
    swift = names(SWIFT, r"static let appkitCounters\s*=\s*\[([^\]]*)\]")
    bad = diff(roc, swift)
    for line in bad:
        print(f"macos-counters-check: {line}")
    if bad:
        return 1
    if not diff(roc, swift[:-1]):
        print("macos-counters-check: the mutant (the last Swift name dropped) was not caught")
        return 1
    print(f"macos-counters-check: {len(swift)} counters agree; the mutant (one Swift name dropped) is caught")
    return 0


if __name__ == "__main__":
    sys.exit(main())
