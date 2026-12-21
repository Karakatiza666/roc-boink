#!/usr/bin/env python3
"""Keep the cookbook's file examples and the files equal (docs/gpu/followups.md 9).

A fenced block in docs/dvui/COOKBOOK.md whose preceding text names a file as
"The script, `examples/dvui/X`" or that follows the heading "## Testing a task"
(the Roc app) must equal that file. `cookbook-files.py check` fails on a difference;
`cookbook-files.py write` writes the files from the cookbook.
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DOC = os.path.join(ROOT, "docs", "dvui", "COOKBOOK.md")

# (heading or text before the block, the file it is)
PAIRS = [
    ("## Testing a task", "examples/dvui/lookup_l3/lookup.roc"),
    ("The script, `examples/dvui/lookup_l3/lookup.test.txt`:", "examples/dvui/lookup_l3/lookup.test.txt"),
]


def block_after(text, marker):
    at = text.index(marker)
    start = text.index("```", at)
    body = text.index("\n", start) + 1
    end = text.index("\n```", body)
    return text[body:end + 1]


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else "check"
    text = open(DOC, encoding="utf-8").read()
    bad = 0
    for marker, rel in PAIRS:
        want = block_after(text, marker)
        path = os.path.join(ROOT, rel)
        if mode == "write":
            with open(path, "w", encoding="utf-8") as f:
                f.write(want)
            print(f"wrote {rel}")
            continue
        got = open(path, encoding="utf-8").read() if os.path.exists(path) else None
        if got != want:
            print(f"{rel} differs from its block in docs/dvui/COOKBOOK.md (scripts/cookbook-files.py write)")
            bad += 1
        else:
            print(f"{rel} equals its cookbook block")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
