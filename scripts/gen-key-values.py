#!/usr/bin/env python3
"""Write the `.key_values` and `.key_codes` fields of packages/html/boink.zon (rows KE1 and KE4, docs/BOINK_SCHEMA.md).

`.key_values`: every named key value of the W3C Recommendation "UI Events KeyboardEvent key
Values" (https://www.w3.org/TR/2025/REC-uievents-key-20250422/): each
`<td class="key-table-key"><code class="key" id="key-NAME">` of a saved copy of that page.
`.key_codes`: every code value of the W3C Recommendation "UI Events KeyboardEvent code Values"
(https://www.w3.org/TR/2025/REC-uievents-code-20250422/): each
`<td class="code-table-code"><code class="code" id="code-NAME">` of a saved copy of that page.
boink checks a string literal compared with `e.key` or `e.code` in a key handler against them.

Run it by hand when W3C publishes a new version; it is not part of the build:

    python3 -B scripts/gen-key-values.py SAVED_KEY_PAGE.html SAVED_CODE_PAGE.html

It replaces the lines between `.key_values = .{` and the `},` that closes the field, and the
same for `.key_codes`.
"""
import re
import sys

ZON = "packages/html/boink.zon"


def field(zon: str, name: str, names: list) -> str:
    m = re.search(r"(^    \.%s = \.\{\n)(.*?)(^    \},\n)" % name, zon, re.S | re.M)
    if not m:
        print(f"gen-key-values: no `.{name} = .{{` field in {ZON}", file=sys.stderr)
        sys.exit(1)
    lines, line = [], "       "
    for n in names:
        item = f' "{n}",'
        if len(line) + len(item) > 100:
            lines.append(line)
            line = "       "
        line += item
    lines.append(line)
    return zon[: m.start(2)] + "\n".join(lines) + "\n" + zon[m.end(2) :]


def names(path: str, pattern: str) -> list:
    found = re.findall(pattern, open(path, encoding="utf-8").read())
    if not found:
        print(f"gen-key-values: no entries in {path}", file=sys.stderr)
        sys.exit(1)
    seen = []
    for n in found:
        if n not in seen:
            seen.append(n)
    return seen


def main() -> int:
    if len(sys.argv) != 3:
        print(__doc__.strip().splitlines()[0], file=sys.stderr)
        print("usage: gen-key-values.py SAVED_KEY_PAGE.html SAVED_CODE_PAGE.html", file=sys.stderr)
        return 2
    keys = names(sys.argv[1], r'<td class="key-table-key"><code class="key" id="key-([^"]+)"')
    codes = names(sys.argv[2], r'<td class="code-table-code"><code class="code" id="code-([^"]+)"')
    zon = open(ZON, encoding="utf-8").read()
    zon = field(field(zon, "key_values", keys), "key_codes", codes)
    open(ZON, "w", encoding="utf-8").write(zon)
    print(f"gen-key-values: {len(keys)} key values and {len(codes)} key codes in {ZON}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
