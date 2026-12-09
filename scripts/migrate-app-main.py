#!/usr/bin/env python3
"""Move apps to one `main : App(Model)` (FL1, docs/BUILD_FLAVORS.md).

    scripts/migrate-app-main.py FILE...

An app header `app [Model, init!, view(, ops)(, keep)] {` becomes `app [Model, main] {`;
`import core.App` goes before the first import, and `main = App.{ init!, view(, ops)(, keep) }`
before the first definition of `init!` (its annotation when it has one). Files that already
name `main` in their header are left as they are. Prints each file it changed; exits 1 when a
header exposes a name it does not know (the file is not changed).
"""
import re
import sys

KNOWN = ["init!", "view", "ops", "keep"]


def migrate(path):
    text = open(path, encoding="utf-8").read()
    m = re.match(r"(?s)(.*?)^app \[([^\]]*)\]", text, re.M)
    if not m:
        return "no app header"
    names = [n.strip() for n in m.group(2).split(",") if n.strip()]
    if "main" in names:
        return "already has main"
    unknown = [n for n in names if n != "Model" and n not in KNOWN]
    if unknown or "Model" not in names or "init!" not in names or "view" not in names:
        return "header [%s]" % ", ".join(names)
    fields = [n for n in KNOWN if n in names]
    start, end = m.span(0)
    text = text[: m.start(0)] + m.group(1) + "app [Model, main]" + text[end:]
    lines = text.split("\n")
    first_import = next((i for i, l in enumerate(lines) if l.startswith("import ")), None)
    if first_import is None:
        return "no import line"
    if "import core.App" not in lines:
        lines.insert(first_import, "import core.App")
    at = next((i for i, l in enumerate(lines) if re.match(r"init! *[:=]", l)), None)
    if at is None:
        return "no top-level init!"
    # Above the comment lines of `init!`.
    while at > 0 and lines[at - 1].startswith("#"):
        at -= 1
    lines[at:at] = ["main = App.{ %s }" % ", ".join(fields), ""]
    open(path, "w", encoding="utf-8").write("\n".join(lines))
    return None


def main():
    bad = 0
    for path in sys.argv[1:]:
        why = migrate(path)
        if why:
            print("%s: not changed: %s" % (path, why), file=sys.stderr)
            bad = 1
        else:
            print(path)
    return bad


if __name__ == "__main__":
    sys.exit(main())
