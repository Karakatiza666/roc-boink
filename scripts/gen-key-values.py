#!/usr/bin/env python3
"""Write the `.key_values` field of packages/html/boink.zon (row KE1, docs/BOINK_SCHEMA.md).

The list is every named key value of the W3C Recommendation "UI Events KeyboardEvent key
Values" (https://www.w3.org/TR/2025/REC-uievents-key-20250422/): each
`<td class="key-table-key"><code class="key" id="key-NAME">` of a saved copy of that page.
boink checks a string literal compared with `e.key` in a key handler against the list.

Run it by hand when W3C publishes a new version; it is not part of the build:

    python3 -B scripts/gen-key-values.py SAVED_PAGE.html

It replaces the lines between `.key_values = .{` and the `},` that closes the field.
"""
import re
import sys

ZON = "packages/html/boink.zon"


def main() -> int:
    if len(sys.argv) != 2:
        print(__doc__.strip().splitlines()[0], file=sys.stderr)
        print("usage: gen-key-values.py SAVED_PAGE.html", file=sys.stderr)
        return 2
    page = open(sys.argv[1], encoding="utf-8").read()
    names = re.findall(r'<td class="key-table-key"><code class="key" id="key-([^"]+)"', page)
    if not names:
        print("gen-key-values: no key-table-key entries in the page", file=sys.stderr)
        return 1
    seen = []
    for n in names:
        if n not in seen:
            seen.append(n)
    zon = open(ZON, encoding="utf-8").read()
    m = re.search(r"(^    \.key_values = \.\{\n)(.*?)(^    \},\n)", zon, re.S | re.M)
    if not m:
        print(f"gen-key-values: no `.key_values = .{{` field in {ZON}", file=sys.stderr)
        return 1
    lines, line = [], "       "
    for n in seen:
        item = f' "{n}",'
        if len(line) + len(item) > 100:
            lines.append(line)
            line = "       "
        line += item
    lines.append(line)
    out = zon[: m.start(2)] + "\n".join(lines) + "\n" + zon[m.end(2) :]
    open(ZON, "w", encoding="utf-8").write(out)
    print(f"gen-key-values: {len(seen)} key values in {ZON}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
