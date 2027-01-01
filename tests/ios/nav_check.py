#!/usr/bin/env python3
"""The native stack of the live iOS app in the simulator (docs/MOBILE_NAVIGATION_DESIGN.md, NV12), for the section ios-live of the Mac job (macos.yml).

    python3 -I tests/ios/nav_check.py script APP         prints BOINK_IOS_PROBE for APP (sheets, tabs, dialog)
    python3 -I tests/ios/nav_check.py check APP CONSOLE  checks the console of that run; exit 1 when a line is missing or wrong

The apps are examples/android/sheets, tabs and dialog, built for iOS. In dialog (GP4) the field `alert` is the title of the alert
that shows (`-` for none): Back goes to the dialog first (its close), not to the screen, the sheet or the leave guard under it. Live/Probe.swift runs the steps through the paths of the user and logs
`[host] ios nav K STEP: FIELDS` 1.1 s after step K, and `[host] ios nav soon K STEP: leaving=N` 100 ms after it. A pop or a close
that waits for UIKit's transition has leaving=1 at 100 ms (the container is attached) and leaving=0 at 1.1 s (it reported the end
before the reserve of 1.35 s)."""
import re
import sys

# APP: the steps, then for each step K the fields that its line must have (word=value, or `texts~TEXT`: the texts of the top screen contain TEXT).
APPS = {
    "sheets": (
        ["press post", "back", "press write", "close", "press write", "fill x", "close", "press leave", "press about", "press done", "link sheets://posts/3"],
        {
            1: ["shown=2", "modals=-", "top=Post 1", "url=/posts/1"],
            2: ["leaving=0", "shown=1", "url=/"],
            3: ["shown=1+1", "modals=half-sheet", "detent=com.apple.UIKit.medium", "bar=true", "top=New post", "url=/compose"],
            4: ["leaving=0", "shown=1", "modals=-", "url=/"],
            5: ["modals=half-sheet", "url=/compose"],
            6: ["back=2", "modals=half-sheet"],
            7: ["back=2", "modals=half-sheet", "url=/compose", "texts~discard the draft? held pop"],
            8: ["leaving=0", "shown=1", "modals=-", "url=/"],
            9: ["shown=1+1", "modals=cover", "bar=true", "top=About", "url=/about"],
            10: ["leaving=0", "shown=1", "modals=-", "url=/"],
            11: ["shown=2", "modals=-", "top=Post 3", "url=/posts/3"],
        },
        {2: 1, 4: 1, 8: 1, 10: 1},
    ),
    "tabs": (
        ["press post", "tab 1", "press result", "tab 0", "back", "tab 2", "press edit", "fill ann", "back", "press leave"],
        {
            1: ["tab=0", "shown=2", "top=Post 1", "url=/posts/1"],
            2: ["tab=1", "shown=1", "top=Find", "url=/search"],
            3: ["tab=1", "shown=2", "top=Post 7", "url=/posts/7"],
            4: ["tab=0", "shown=2", "top=Post 1", "url=/posts/1"],
            5: ["leaving=0", "tab=0", "shown=1", "top=Start", "url=/"],
            6: ["tab=2", "shown=1", "top=Me", "url=/profile"],
            7: ["tab=2", "shown=2", "top=Edit profile", "url=/profile/edit"],
            8: ["back=2"],
            9: ["back=2", "shown=2", "url=/profile/edit", "texts~discard the name? held pop"],
            10: ["leaving=0", "shown=1", "top=Me", "url=/profile"],
        },
        {5: 1, 10: 1},
    ),
    "dialog": (
        ["press ask", "alert yes", "press ask", "back", "press edit", "press ask", "back", "fill x", "back", "back", "back", "alert discard",
         "press share", "press ask", "back", "press ask", "alert OK", "close"],
        {
            1: ["shown=1", "alert=Keep the photo?", "url=/"],
            2: ["alert=-", "url=/", "texts~home answer yes closes 0"],
            3: ["alert=Keep the photo?"],
            4: ["leaving=0", "shown=1", "alert=-", "url=/", "texts~home answer yes closes 1"],
            5: ["shown=2", "top=Edit", "url=/edit", "alert=-"],
            6: ["shown=2", "alert=Rename the file?"],
            7: ["leaving=0", "shown=2", "alert=-", "url=/edit", "texts~edit closes 1"],
            8: ["back=2"],
            9: ["back=2", "shown=2", "url=/edit", "alert=Discard the draft?"],
            10: ["back=2", "shown=2", "url=/edit", "alert=-"],
            11: ["back=2", "shown=2", "url=/edit", "alert=Discard the draft?"],
            12: ["leaving=0", "shown=1", "alert=-", "url=/"],
            13: ["shown=1+1", "modals=half-sheet", "url=/share", "alert=-"],
            14: ["modals=half-sheet", "alert=Shared"],
            15: ["modals=half-sheet", "url=/share", "alert=-", "texts~share closes 1"],
            16: ["alert=Shared"],
            17: ["modals=half-sheet", "alert=-", "texts~share closes 2"],
            18: ["leaving=0", "shown=1", "modals=-", "url=/", "alert=-"],
        },
        {4: 0, 7: 0, 10: 0, 15: 0},
    ),
}

FIELD = re.compile(r"(\w+)=(.*?)(?= \w+=|$)")


def fields(rest):
    return {m.group(1): m.group(2) for m in FIELD.finditer(rest)}


def check(app, text):
    steps, want, soon = APPS[app]
    lines = [ln.rstrip("\r") for ln in text.split("\n")]
    bad = []
    for k, step in enumerate(steps, 1):
        head = f"[host] ios nav {k} {step}: "
        got = [ln[len(head):] for ln in lines if ln.startswith(head)]
        if len(got) != 1 or got[0] == "not done":
            bad.append(f"step {k} {step}: {len(got)} lines {got[:1]}")
            continue
        f = fields(got[0])
        for w in want.get(k, []):
            if "~" in w:
                name, part = w.split("~", 1)
                if part not in f.get(name, ""):
                    bad.append(f"step {k} {step}: {name} has no '{part}': {got[0]}")
            else:
                name, value = w.split("=", 1)
                if f.get(name) != value:
                    bad.append(f"step {k} {step}: {name}={f.get(name)}, want {value}: {got[0]}")
        if k in soon:
            s = [ln for ln in lines if ln.startswith(f"[host] ios nav soon {k} {step}: ")]
            if s != [f"[host] ios nav soon {k} {step}: leaving={soon[k]}"]:
                bad.append(f"step {k} {step}: 100 ms after it {s}, want leaving={soon[k]} (the exit waits for the container)")
    if "[host] ios nav done" not in lines:
        bad.append("no '[host] ios nav done'")
    if any("boink-ios:" in ln for ln in lines):
        bad.append("a fatal line 'boink-ios:'")
    if any(ln.startswith("[host] stack:") or "history entries" in ln for ln in lines):
        bad.append("a D2 line: live screens and history entries differ")
    return bad


def main():
    a = sys.argv[1:]
    if len(a) == 2 and a[0] == "script" and a[1] in APPS:
        print("nav:" + ",".join(APPS[a[1]][0]))
        return 0
    if len(a) == 3 and a[0] == "check" and a[1] in APPS:
        with open(a[2], encoding="utf-8", errors="replace") as h:
            bad = check(a[1], h.read())
        for b in bad:
            print(f"FAIL {a[1]}: {b}")
        print(f"nav {a[1]}: {'pass' if not bad else f'{len(bad)} failures'}")
        return 1 if bad else 0
    print(__doc__.split("\n\n")[1], file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main())
