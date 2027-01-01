#!/usr/bin/env python3
# The steps of a README as a shell script: python3 -I steps.py README.md SECTION > steps.sh
# It runs each `sh` block of the section as it is, and writes each other block to the file that the
# paragraph above the block names first in backticks. "Add" in that paragraph: to the end of the file.
import re, sys

path, title = sys.argv[1:]
# A comment of Roc code can start with `## ` too, but it has no empty line after it.
m = re.search(rf"^## {re.escape(title)}\n(.*?)(?=^## [^\n]*\n\n)", open(path, encoding="utf-8").read(), re.M | re.S)
if not m:
    sys.exit(f"{path}: no section ## {title}")
blocks = re.findall(r"((?:^(?!```|\|)[^\n]+\n)*)\n```(\w*)\n(.*?)^```$", m.group(1), re.M | re.S)
if 2 * len(blocks) != len(re.findall(r"^```", m.group(1), re.M)):
    sys.exit(f"{path}: a block of ## {title} has no paragraph above it")
print("set -euo pipefail")
for above, kind, text in blocks:
    if kind == "sh":
        print(text, end="")
        continue
    name = re.search(r"`([\w/]+\.\w+)`", above)
    if not name:
        sys.exit(f"{path}: no file name above the block {text.splitlines()[0]!r}")
    print(f"cat >{'>' if above.startswith('Add') else ''} {name.group(1)} <<'BLOCK'\n{text}BLOCK")
