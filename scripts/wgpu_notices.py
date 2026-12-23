#!/usr/bin/env python3
"""The Rust standard library texts inside wgpu-native's license list (GPUREL2). The list is one
file: an app that carries it has every license text in full.

    wgpu_notices.py check FILE      fail unless FILE has each text that it names, unchanged, and a
                                    block for each crate text number of its table
    wgpu_notices.py section DIR     print the section for the texts of DIR (NAME, or licenses/NAME)

scripts/wgpu-licenses.py writes the section; tests/android/apk_check.py, release-android.sh and
release-macos.sh call `check` on the file that the APK, the bundle and `boink build` carry."""
import hashlib
import os
import re
import sys

HEAD = "### Rust standard library texts"
# Without these, the list is not a license list of the Rust standard library.
NEEDED = ("COPYRIGHT-library.html", "Apache-2.0.txt", "MIT.txt")


def fence(text):
    return "`" * max(3, 1 + max((len(m) for m in re.findall(r"`+", text)), default=0))


def sha(text):
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def section(files):
    """FILES: {name below licenses/rust: path}."""
    texts = {}
    for name, path in files.items():
        with open(path, encoding="utf-8", errors="replace", newline="") as f:
            texts[name] = f.read().strip("\n")
    out = [HEAD, "", f"The {len(texts)} files of `licenses/rust/` of the Rust distribution, each in full below.", ""]
    out += [f"- `licenses/rust/{n}`, sha256 `{sha(t)}`" for n, t in texts.items()]
    for n, t in texts.items():
        out += ["", f"#### `licenses/rust/{n}`", "", fence(t), t, fence(t)]
    return "\n".join(out) + "\n"


def check(text):
    """The problems of the list TEXT (the content of the whole file)."""
    bad = []
    at = text.rfind(f"\n{HEAD}\n")
    if at < 0:
        return [f"no section '{HEAD}'"]
    crates, rust = text[:at], text[at:]
    listed = re.findall(r"^- `licenses/rust/([^`]+)`, sha256 `([0-9a-f]{64})`$", rust, re.M)
    count = re.search(r"^The (\d+) files of `licenses/rust/`", rust, re.M)
    if not count or int(count[1]) != len(listed):
        bad.append(f"the list names {len(listed)} texts, not {count[1] if count else '?'}")
    for n in NEEDED:
        if n not in dict(listed):
            bad.append(f"licenses/rust/{n} is not named")
    for name, want in listed:
        m = re.search(rf"^#### `licenses/rust/{re.escape(name)}`\n\n(`{{3,}})\n(.*?)\n\1$", rust, re.M | re.S)
        if not m:
            bad.append(f"no text of licenses/rust/{name}")
        elif sha(m[2]) != want:
            bad.append(f"the text of licenses/rust/{name} is not whole")
    rows = re.findall(r"^\| [^|]+ \| [^|]+ \| [^|]+ \| (?:yes|no, builds it) \| ([0-9, ]+) \|$", crates, re.M)
    for n in sorted({int(x) for r in rows for x in r.split(",")}):
        if not re.search(rf"^#### {n}\n\n.+?\n\n`{{3,}}\n", crates, re.M | re.S):
            bad.append(f"no crate license text {n}")
    return bad


if __name__ == "__main__":
    args = sys.argv[1:]
    if args[:1] == ["check"] and len(args) == 2:
        with open(args[1], encoding="utf-8", newline="") as f:
            problems = check(f.read())
        for p in problems:
            print(f"wgpu-notices: {args[1]}: {p}", file=sys.stderr)
        sys.exit(1 if problems else 0)
    if args[:1] == ["section"] and len(args) == 2:
        d = args[1]
        found = {f: os.path.join(d, f) for f in sorted(os.listdir(d)) if os.path.isfile(os.path.join(d, f))}
        sub = os.path.join(d, "licenses")
        if os.path.isdir(sub):
            found |= {f: os.path.join(sub, f) for f in sorted(os.listdir(sub))}
        sys.stdout.write(section(found))
        sys.exit(0)
    sys.exit(__doc__)
