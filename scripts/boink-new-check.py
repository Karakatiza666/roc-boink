#!/usr/bin/env python3
"""The checks of `boink new` (BN1, zig/boink/src/new.zig), apart from boink's own code.

  boink-new-check.py resolve TEMPLATES URLS...
      every placeholder {{NAME}} of every file of TEMPLATES/*/ is a bundle of the URL lists
      (urls.txt or manifest-macos.json; the rows of all lists together).
  boink-new-check.py compare TEMPLATE_DIR OUT_DIR URLS...
      OUT_DIR holds exactly the files of TEMPLATE_DIR, each the template with only its
      placeholders replaced by the URLs, byte for byte.
  boink-new-check.py rules TEMPLATES URLS...
      the template rules (RELEASING.md, "template/ in a platform bundle"):
      1. a placeholder is only the whole string of an entry of an app header
         (`name: "{{key}}"` or `pf: platform "{{key}}"`) of src/app.roc,
         src/server.roc or src/Build.roc; no other file and no other part of those files has `{{`;
      2. no header entry is `roc:`;
      3. each key is the name of a row of the URL lists, and the URL of each row ends in
         `/<name>-<hash>.tar.zst`; a row of a third-party package (basic-webserver, http)
         is a release of roc-lang instead;
      5. no template file has `https://` or `-<hash>.tar.zst`.
      6. each template has a spec: a `src/specs/*.scm` file (`boink test` runs it).
      (Rule 4, an unknown key is an error, is in boink new and in resolve.)
Exit 1 with a message on the first problem."""
import json, os, re, sys

def tree(d):
    """The files under D as sorted paths from D with `/` (a template may have subdirectories)."""
    return sorted(os.path.relpath(os.path.join(r, f), d).replace(os.sep, "/") for r, _, fs in os.walk(d) for f in fs)


# The app file of a template: the one that gets the `roc:` entry.
APP = "src/app.roc"

PLACE = re.compile(rb"\{\{([^{}]*)\}\}")
HEADER = re.compile(rb"\Aapp \[[^\]]*\] \{\n((?:\t[a-z_][a-z0-9_]*: (?:platform )?\"[^\"\n]*\",\n)+)\}\n")
ENTRY = re.compile(rb'\t([a-z_][a-z0-9_]*): (?:platform )?"([^"\n]*)",\n')
ASSET = re.compile(rb"-[A-Za-z0-9]+\.tar\.zst")
HEADER_FILES = (APP, "src/server.roc", "src/Build.roc")
# The rows that are no bundle of the release (zig/boink/src/new.zig `third_party`).
THIRD_PARTY = (b"basic-webserver", b"http")
THIRD_PARTY_URL = rb"https://github\.com/roc-lang/.*/[A-Za-z0-9]+\.tar\.zst"


def rules(tdir, urls):
    for row, url in urls.items():
        if row in THIRD_PARTY:
            if not re.fullmatch(THIRD_PARTY_URL, url):
                sys.exit(f"rule 3: the row {row.decode()} has the URL {url.decode()}, not a release of roc-lang")
        elif not re.fullmatch(rb".*/" + re.escape(row) + rb"-[A-Za-z0-9]+\.tar\.zst", url):
            sys.exit(f"rule 3: the row {row.decode()} has the URL {url.decode()}, not .../{row.decode()}-<hash>.tar.zst")
    n = 0
    for p in sorted(os.listdir(tdir)):
        names = tree(os.path.join(tdir, p))
        if APP not in names:
            sys.exit(f"{tdir}/{p} has no {APP}")
        if not any(f.startswith("src/specs/") and f.endswith(".scm") for f in names):
            sys.exit(f"rule 6: {tdir}/{p} has no spec (src/specs/*.scm)")
        for f in names:
            path = os.path.join(tdir, p, f)
            text = open(path, "rb").read()
            if b"https://" in text or ASSET.search(text):
                sys.exit(f"rule 5: {path} has a filled URL (https:// or -<hash>.tar.zst)")
            if f not in HEADER_FILES:
                if b"{{" in text:
                    sys.exit(f"rule 1: {path} has a placeholder; only an app header has them")
                continue
            m = HEADER.match(text)
            if not m:
                sys.exit(f"rule 1: {path} does not start with an app header of `name: \"...\",` entries, one a line")
            if b"{{" in text[m.end():]:
                sys.exit(f"rule 1: {path} has a placeholder after its header")
            for name, value in ENTRY.findall(m.group(1)):
                if name == b"roc":
                    sys.exit(f"rule 2: {path} has a roc: entry (Talon writes the pin)")
                if b"{{" in value or b"}}" in value:
                    k = re.fullmatch(rb"\{\{([a-z0-9-]+)\}\}", value)
                    if not k:
                        sys.exit(f"rule 1: the {name.decode()} entry of {path} is not one whole placeholder")
                    if k.group(1) not in urls:
                        sys.exit(f"rule 3: {{{{{k.group(1).decode()}}}}} of {path} is no row of the URL lists")
                    n += 1
    print(f"[boink-new-check] rules: the {n} placeholders of {tdir} keep rules 1, 2, 3 and 5")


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
            for f in tree(os.path.join(args[0], p)):
                path = os.path.join(args[0], p, f)
                text = open(path, "rb").read()
                fill(text, urls, path)
                n += len(PLACE.findall(text))
        print(f"[boink-new-check] resolve: the {n} placeholders of {args[0]} resolve")
    elif cmd == "rules" and len(args) >= 2:
        rules(args[0], rows(args[1:]))
    elif cmd == "compare" and len(args) >= 3:
        tdir, out, urls = args[0], args[1], rows(args[2:])
        pin = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".roc-version"), "rb").read().strip()
        want, got = tree(tdir), tree(out)
        if want != got:
            sys.exit(f"{out} has the files {got}, not {want}")
        for f in want:
            exp = fill(open(os.path.join(tdir, f), "rb").read(), urls, os.path.join(tdir, f))
            if f == APP:  # boink new adds the Roc pin as the last header entry
                exp = exp.replace(b"\n}\n", b'\n\troc: "' + pin + b'",\n}\n', 1)
            if open(os.path.join(out, f), "rb").read() != exp:
                sys.exit(f"{out}/{f} is not {tdir}/{f} with its placeholders replaced")
        print(f"[boink-new-check] compare: {out} is {tdir} with its placeholders replaced and the Roc pin")
    else:
        sys.exit(__doc__)


main()
