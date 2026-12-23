"""The parts that the license scripts of the prebuilt hosts share (scripts/blitz-licenses.py for the
Blitz host, scripts/accesskit-licenses.py for AccessKit's libaccesskit.a): the crates of a
`cargo tree --locked` and the license files of a crate's source. Not run; imported."""
import json
import os
import re
import shutil
import subprocess
import sys

LICENSE_FILE = re.compile(r"^(un)?licen[sc]e|^copying|^copyright|^notice", re.I)
NOT_BUILT = re.compile(r"/(tests?|examples|benches|assets/images|testing-tools|vendored_python|\.git)(/|$)")


def find_cargo():
    """The cargo to run: $CARGO, else cargo on PATH, else ~/.cargo/bin/cargo. Exits when none runs."""
    cands = [os.environ["CARGO"]] if os.environ.get("CARGO") else \
        [shutil.which("cargo"), os.path.expanduser("~/.cargo/bin/cargo")]
    for c in cands:
        found = c and shutil.which(c)
        if found:
            return found
    sys.exit("cargo: not found (set CARGO, or put cargo on PATH or in ~/.cargo/bin)")


def read(path):
    with open(path, encoding="utf-8", errors="replace") as f:
        return f.read().strip("\n")


def block(text):
    fence = "`" * max(3, 1 + max((len(m) for m in re.findall(r"`+", text)), default=0))
    return f"{fence}\n{text}\n{fence}"


def graph(cargo, cwd, targets, who, forbidden=None, offline=True, what="graph"):
    """[(package of cargo metadata, 'linked' or 'build')] of the crate in CWD for TARGETS: the
    packages of `cargo tree` with normal and build dependencies (proc macros too); 'linked' are those
    of normal dependencies without proc macros. A crate of FORBIDDEN (name -> reason) fails."""
    common = ["--locked", *(["--offline"] if offline else [])]

    def run(*args):
        r = subprocess.run(args, cwd=cwd, capture_output=True, text=True)
        if r.returncode:
            sys.exit(f"{who}: {' '.join(args)}: {r.stderr.strip()[-600:]}")
        return r.stdout

    tree = [cargo, "tree", *common, *(a for t in targets for a in ("--target", t)), "--prefix", "none", "--no-dedupe", "--format", "{p}"]

    def keys(edges):
        out = set()
        for l in run(*tree, "-e", edges).splitlines():
            if not l:
                continue
            m = re.match(r"^(\S+) v(\S+)((?: \([^)]*\))*)$", l)
            if not m:
                sys.exit(f"{who}: cargo tree printed {l!r}")
            path = [p for p in re.findall(r"\(([^)]*)\)", m[3]) if p.startswith("/")]
            out.add((m[1], m[2], path[0] if path else None))
        return out

    linked, all_ = keys("normal,no-proc-macro"), keys("normal,build")
    meta = json.loads(run(cargo, "metadata", "--format-version", "1", *(a for t in targets for a in ("--filter-platform", t)), *common))
    found = {}
    for p in meta["packages"]:
        d = os.path.dirname(p["manifest_path"])
        found[(p["name"], p["version"], None if p["source"] else d)] = p
    for n, v, _ in sorted(all_, key=str):
        if n in (forbidden or {}):
            sys.exit(f"{who}: {n} {v} is in the {what}: {forbidden[n]}")
    missing = [k for k in all_ if k not in found]
    if missing:
        sys.exit(f"{who}: not in cargo metadata: {missing}")
    return [(found[k], "linked" if k in linked else "build") for k in sorted(all_, key=lambda k: (k[0], k[1], k[2] or ""))]


def own_texts(d):
    """The license files of a crate's source: its own, the nested ones (third-party code in it), and
    for a crate of a checked out repository (Blitz) those of the repository."""
    out = [os.path.join(d, f) for f in sorted(os.listdir(d)) if LICENSE_FILE.match(f) and os.path.isfile(os.path.join(d, f))]
    if not out:
        up = d
        while "/blitz-src/" in up and not os.path.isdir(os.path.join(up, ".git")):
            up = os.path.dirname(up)
        if up.endswith("/blitz-src") or os.path.isdir(os.path.join(up, ".git")):
            out = [os.path.join(up, f) for f in sorted(os.listdir(up)) if LICENSE_FILE.match(f)]
    for at, _, fs in os.walk(d):
        if at == d or NOT_BUILT.search(at[len(d):]):
            continue
        out += [os.path.join(at, f) for f in sorted(fs) if LICENSE_FILE.match(f) and not re.search(r"\.(rs|py|c|h)$", f)]
    return out
