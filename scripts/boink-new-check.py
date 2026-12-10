#!/usr/bin/env python3
"""The checks of `boink new` (BN1, zig/boink/src/new.zig), apart from boink's own code.

  boink-new-check.py resolve TEMPLATES URLS...
      every placeholder {{NAME}} of every file of TEMPLATES/*/ is a bundle of the URL lists
      (urls.txt or manifest-macos.json; the rows of all lists together).
  boink-new-check.py compare TEMPLATE_DIR OUT_DIR URLS...
      OUT_DIR holds exactly the files of TEMPLATE_DIR, each the template with only its
      placeholders replaced by the URLs, byte for byte.
Exit 1 with a message on the first problem."""
import json, os, re, sys

PLACE = re.compile(rb"\{\{([^{}]*)\}\}")


def rows(paths):
    out = {}
    for p in paths:
        text = open(p, "rb").read()
        if text.lstrip().startswith(b"{"):
            for f in json.loads(text)["files"]:
                out[f["name"].encode()] = f["url"].encode()
        else:
            for line in text.decode().splitlines():
                words = line.split()
                if words and not words[0].startswith("#"):
                    out[words[0].encode()] = words[1].encode()
    return out


def fill(text, urls, where):
    def one(m):
        if m.group(1) not in urls:
            sys.exit(f"{where}: no URL of {{{{{m.group(1).decode()}}}}} in the URL lists")
        return urls[m.group(1)]
    return PLACE.sub(one, text)


def main():
    cmd, *args = sys.argv[1:] or [""]
    if cmd == "resolve" and len(args) >= 2:
        urls, n = rows(args[1:]), 0
        for p in sorted(os.listdir(args[0])):
            for f in sorted(os.listdir(os.path.join(args[0], p))):
                path = os.path.join(args[0], p, f)
                text = open(path, "rb").read()
                fill(text, urls, path)
                n += len(PLACE.findall(text))
        print(f"[boink-new-check] resolve: the {n} placeholders of {args[0]} resolve")
    elif cmd == "compare" and len(args) >= 3:
        tdir, out, urls = args[0], args[1], rows(args[2:])
        want, got = sorted(os.listdir(tdir)), sorted(os.listdir(out))
        if want != got:
            sys.exit(f"{out} has the files {got}, not {want}")
        for f in want:
            exp = fill(open(os.path.join(tdir, f), "rb").read(), urls, os.path.join(tdir, f))
            if open(os.path.join(out, f), "rb").read() != exp:
                sys.exit(f"{out}/{f} is not {tdir}/{f} with its placeholders replaced")
        print(f"[boink-new-check] compare: {out} is {tdir} with its placeholders replaced")
    else:
        sys.exit(__doc__)


main()
