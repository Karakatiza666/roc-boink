#!/usr/bin/env python3
"""Move apps to one `main : App(Model)` (FL1, docs/BUILD_FLAVORS.md).

    scripts/migrate-app-main.py [--any-platform] FILE...

An app header `app [Model, init!, view(, ops)(, keep)] {` (the names in any order) becomes
`app [Model, main] {`; `import core.App` goes before the first import, and
`main = App.{ init!, view(, ops)(, keep) }` before the first definition of `init!` (its
annotation when it has one, above its comment lines).

Left as they are, by rule:
- a file that already names `main` in its header;
- a `Build.roc` (a plugin-platform build file, PL1: not an `App`);
- an app whose platform is not one of the repo's app platforms (`platforms/web/`,
  `platforms/blitz/`, `platforms/dvui/` or `platforms/macos/` in its `platform "..."` path),
  unless `--any-platform` is given (an app on a released bundle, whose platform is a URL).
  A test platform with its own `requires` (tests/*/fiberpf) takes no `App`.
Prints each file it changed, and each file it left by rule on stderr with the rule. Exits 1
when a header exposes a name it does not know (the file is not changed).
"""
import os
import re
import sys

KNOWN = ["init!", "view", "ops", "keep"]
APP_PLATFORMS = re.compile(r'platform "[^"]*\bplatforms/(web|blitz|dvui|macos)/[^"/]*"')


def skip_rule(path, text, any_platform):
    """Why the file is no app to migrate (None: it is one)."""
    if os.path.basename(path) == "Build.roc":
        return "a Build.roc is not an App"
    if not any_platform and not APP_PLATFORMS.search(text):
        return "the platform is not an App platform of the repo"
    return None


def migrate(path, any_platform=False):
    """None when changed; ("skip", why) when left by rule; ("bad", why) on an error."""
    text = open(path, encoding="utf-8").read()
    why = skip_rule(path, text, any_platform)
    if why:
        return ("skip", why)
    m = re.match(r"(?s)(.*?)^app \[([^\]]*)\]", text, re.M)
    if not m:
        return ("bad", "no app header")
    names = [n.strip() for n in m.group(2).split(",") if n.strip()]
    if "main" in names:
        return ("skip", "already has main")
    unknown = [n for n in names if n != "Model" and n not in KNOWN]
    if unknown or "Model" not in names or "init!" not in names or "view" not in names:
        return ("bad", "header [%s]" % ", ".join(names))
    fields = [n for n in KNOWN if n in names]
    text = text[: m.start(0)] + m.group(1) + "app [Model, main]" + text[m.end(0):]
    lines = text.split("\n")
    first_import = next((i for i, l in enumerate(lines) if l.startswith("import ")), None)
    if first_import is None:
        return ("bad", "no import line")
    if "import core.App" not in lines:
        lines.insert(first_import, "import core.App")
    at = next((i for i, l in enumerate(lines) if re.match(r"init! *[:=]", l)), None)
    if at is None:
        return ("bad", "no top-level init!")
    # Above the comment lines of `init!`.
    while at > 0 and lines[at - 1].startswith("#"):
        at -= 1
    lines[at:at] = ["main = App.{ %s }" % ", ".join(fields), ""]
    open(path, "w", encoding="utf-8").write("\n".join(lines))
    return None


def main(argv):
    any_platform = "--any-platform" in argv
    bad = 0
    for path in [a for a in argv if a != "--any-platform"]:
        r = migrate(path, any_platform)
        if r is None:
            print(path)
        elif r[0] == "skip":
            print("%s: left: %s" % (path, r[1]), file=sys.stderr)
        else:
            print("%s: not changed: %s" % (path, r[1]), file=sys.stderr)
            bad = 1
    return bad


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
