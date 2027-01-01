#!/usr/bin/env python3
# The package.toml of each release bundle: the metadata that the Talon registry shows (docs/RELEASING.md "package.toml").
#   python3 -I scripts/package-toml.py                 check the source file of every bundle in SOURCES
#   python3 -I scripts/package-toml.py stage NAME DIR  copy the source file of bundle NAME to DIR/package.toml, then check it
#   python3 -I scripts/package-toml.py check FILE...   check each FILE
#   python3 -I scripts/package-toml.py --self-test     each mutant of a good file must fail
import os, re, shutil, subprocess, sys, tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# Bundle name -> the folder of its source main.roc, which holds its package.toml.
SOURCES = {
    "roc-boink-core": "packages/core",
    "roc-boink-html": "packages/html",
    "roc-boink-markdown": "packages/markdown",
    "roc-boink-rocl": "packages/rocl",
    "rocl": "programs/rocl",
    "roc-boink-html-widgets": "packages/ui",
    "roc-boink-valid": "packages/valid",
    "roc-boink-appkit": "packages/macos",
    "roc-boink-plugin-api": "packages/plugin",
    "roc-boink-dvui": "packages/dvui",
    "roc-boink-mobile": "packages/mobile",
    "roc-boink-devmode": "packages/devmode",
    "rocco": "packages/rocco",
    "roc-boink-live": "packages/live",
    "plugin-markdown": "plugins/markdown",
    "plugin-rocl": "plugins/rocl",
    "roc-boink-web": "platforms/web",
    "roc-boink-spec-platform": "platforms/spec",
    "roc-boink-blitz": "platforms/blitz",
    "roc-boink-macos": "platforms/macos",
    "roc-boink-plugin": "platforms/plugin",
    "roc-boink-dvui-platform": "platforms/dvui",
    "roc-boink-android": "platforms/android",
    "roc-boink-ios": "platforms/ios",
    "roc-boink-tool": "platforms/boink-tool",
    "boink": "platforms/boink-tool/app",
}
# The same for the bundle whose source is in the checkout of rocconstein (scripts/fetch-rocconstein.sh).
ROCCONSTEIN = {"plugin-assets": ".tmp/rocconstein/plugins/assets", "plugin-lint": ".tmp/rocconstein/plugins/lint", "plugin-scenery": ".tmp/rocconstein/plugins/scenery"}

# `boink`: the oldest boink that compiles the package's templates (PACKAGE BOINK, zig/boink/src/main.zig).
KEYS = {"description", "tags", "license", "docs", "examples", "boink"}
DROPPED = {"roc", "roc-lang", "package", "library", "platform"}
MAX_BYTES = 16 * 1024
REPO = "https://github.com/Karakatiza666/roc-boink/"


def slugs(path):
    # The anchors that GitHub gives the headings of a Markdown file.
    out, seen, fence = set(), {}, False
    for line in open(path, encoding="utf-8"):
        if line.startswith("```"):
            fence = not fence
            continue
        m = None if fence else re.match(r"#{1,6} +(.*?) *#* *$", line.rstrip("\n"))
        if not m:
            continue
        s = re.sub(r"[^\w\- ]", "", m.group(1).strip().lower()).replace(" ", "-")
        n = seen.get(s, 0)
        seen[s] = n + 1
        out.add(s if n == 0 else f"{s}-{n}")
    return out


def check_docs(url):
    if not isinstance(url, str) or not re.fullmatch(r"https://[^\s]+", url):
        return ["docs: not a URL that starts with https://"]
    m = re.fullmatch(re.escape(REPO) + r"(blob|tree)/master/([^#?]+)(?:#(.+))?", url)
    if not url.startswith(REPO):
        return []
    if not m:
        return [f"docs: a URL of this repo must be {REPO}blob/master/PATH or tree/master/PATH"]
    kind, rel, anchor = m.groups()
    path = os.path.join(ROOT, rel)
    if kind == "blob" and not os.path.isfile(path) or kind == "tree" and not os.path.isdir(path):
        return [f"docs: {rel} is not a {'file' if kind == 'blob' else 'folder'} of the repo"]
    if anchor and (not rel.endswith(".md") or anchor not in slugs(path)):
        return [f"docs: {rel} has no heading #{anchor}"]
    return []


def check_text(data):
    # The faults of one package.toml (bytes); an empty list when it is good.
    import tomllib

    if len(data) > MAX_BYTES:
        return [f"larger than {MAX_BYTES} bytes ({len(data)})"]
    try:
        doc = tomllib.loads(data.decode("utf-8"))
    except (UnicodeDecodeError, tomllib.TOMLDecodeError) as e:
        return [f"not valid TOML: {e}"]
    bad = [f"unknown key {k!r} (known: {', '.join(sorted(KEYS))})" for k in sorted(set(doc) - KEYS)]
    if "description" in doc:
        d = doc["description"]
        if not isinstance(d, str) or not 1 <= len(d) <= 90:
            bad.append("description: not a string of 1 to 90 characters")
        elif d != d.strip() or re.search(r"[\x00-\x1f\x7f`*]", d):
            bad.append("description: not one line of plain text (no newline, control character, backtick, star or outer space)")
    if "tags" in doc:
        t = doc["tags"]
        if not isinstance(t, list) or len(t) > 8:
            bad.append("tags: not a list of at most 8")
        else:
            for x in t:
                if not isinstance(x, str) or not re.fullmatch(r"[a-z0-9-]{1,30}", x):
                    bad.append(f"tags: {x!r} is not 1 to 30 of a-z, 0-9 and -")
                elif x in DROPPED:
                    bad.append(f"tags: Talon drops {x!r}")
            if len(set(map(str, t))) != len(t):
                bad.append("tags: a tag is there two times")
    if "license" in doc and not (isinstance(doc["license"], str) and re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9.+-]*", doc["license"])):
        bad.append("license: not an SPDX id (letters, digits, '.', '+' and '-')")
    if "boink" in doc and not (isinstance(doc["boink"], str) and re.fullmatch(r"\d+\.\d+\.\d+", doc["boink"])):
        bad.append('boink: not a version such as "0.0.10"')
    if "docs" in doc:
        bad += check_docs(doc["docs"])
    if "examples" in doc:
        e = doc["examples"]
        if not isinstance(e, str):
            bad.append("examples: not a string")
        elif sum(1 for l in e.splitlines() if l.startswith("```")) % 2:
            bad.append("examples: a ``` block is not closed")
        elif not re.search(r"(?ms)^```roc\n.+?^```$", e):
            bad.append("examples: no ```roc block")
    return bad


def check_file(path):
    try:
        data = open(path, "rb").read()
    except OSError as e:
        return [f"cannot read: {e}"]
    return check_text(data)


def stage(name, dest):
    source = {**SOURCES, **ROCCONSTEIN}.get(name)
    if source is None:
        sys.exit(f"package-toml: no package.toml source for the bundle {name!r}: add it to SOURCES in scripts/package-toml.py")
    src = os.path.join(ROOT, source, "package.toml")
    if not os.path.isfile(src):
        sys.exit(f"package-toml: {os.path.relpath(src, ROOT)} is missing (the package.toml of the bundle {name})")
    out = os.path.join(dest, "package.toml")
    shutil.copyfile(src, out)
    os.chmod(out, 0o644)
    bad = check_file(out)
    if bad:
        sys.exit("".join(f"package-toml: {os.path.relpath(src, ROOT)}: {b}\n" for b in bad).rstrip())


def check_all():
    bad = []
    here = {**SOURCES, **(ROCCONSTEIN if os.path.isdir(os.path.join(ROOT, ".tmp/rocconstein")) else {})}
    for name, d in here.items():
        p = os.path.join(d, "package.toml")
        if not os.path.isfile(os.path.join(ROOT, d, "main.roc")):
            bad.append(f"{d}: no main.roc (the source of {name})")
        bad += [f"{p}: {b}" for b in check_file(os.path.join(ROOT, p))]
    tracked = subprocess.run(["git", "-C", ROOT, "ls-files", "*package.toml"], capture_output=True, text=True, check=True).stdout.split()
    known = {os.path.join(d, "package.toml") for d in SOURCES.values()}
    bad += [f"{p}: in no row of SOURCES" for p in tracked if os.path.basename(p) == "package.toml" and p not in known]
    # Each bundle is made by a release script: one of them calls `bundle NAME`, sets NAME=, or
    # stages NAME for release_plugins, alone or in a `for name in` list.
    import glob

    made = "".join(open(f, encoding="utf-8").read() for f in glob.glob(os.path.join(ROOT, "scripts", "release*.sh")))
    bad += [f"{name}: no scripts/release*.sh makes this bundle" for name in here if not re.search(r"(bundle |NAME=|plugin_of_boink |\$stage/|for name in [^;\n]*)" + re.escape(name) + r"(?![\w-])", made)]
    for b in bad:
        print(f"package-toml: {b}", file=sys.stderr)
    if bad:
        sys.exit(1)
    print(f"package-toml: {len(here)} package.toml files pass")


def self_test():
    good = open(os.path.join(ROOT, SOURCES["roc-boink-core"], "package.toml"), "rb").read().decode()
    assert not check_text(good.encode()), check_text(good.encode())
    assert not check_text(('boink = "0.0.10"\n' + good).encode()), "the key boink must pass"

    def sub(old, new):
        assert re.search(old, good, re.M), old
        return re.sub(old, new, good, count=1, flags=re.M)

    base = REPO + "blob/master/"
    mutants = {
        "description of 91 characters": sub(r'^description = ".*"$', 'description = "' + "a" * 91 + '"'),
        "empty description": sub(r'^description = ".*"$', 'description = ""'),
        "description of two lines": sub(r'^description = ".*"$', 'description = """one\ntwo"""'),
        "description with a backtick": sub(r'^description = ".*"$', 'description = "the `View` type"'),
        "upper-case tag": sub(r"^tags = \[", 'tags = ["Ui", '),
        "9 tags": sub(r"^tags = .*$", "tags = [" + ", ".join(f'"t{i}"' for i in range(9)) + "]"),
        "tag of 31 characters": sub(r"^tags = \[", 'tags = ["' + "a" * 31 + '", '),
        "dropped tag roc": sub(r"^tags = \[", 'tags = ["roc", '),
        "tag two times": sub(r"^tags = \[", 'tags = ["x", "x", '),
        "tags as a string": sub(r"^tags = .*$", 'tags = "ui"'),
        "docs with http://": sub(r'^docs = ".*"$', 'docs = "http://example.com/"'),
        "docs to a missing file": sub(r'^docs = ".*"$', f'docs = "{base}docs/NO_SUCH.md"'),
        "docs to a missing heading": sub(r'^docs = ".*"$', f'docs = "{base}docs/GUIDE.md#no-such-heading"'),
        "license with a space": sub(r'^license = ".*"$', 'license = "UPL 1.0"'),
        "unknown key": good + '\nicon = "x.png"\n',
        "boink with two numbers": sub(r"^description", 'boink = "1.0"\ndescription'),
        "boink as a number": sub(r"^description", "boink = 1\ndescription"),
        "examples with no roc block": good.replace("```roc\n", "```sh\n"),
        "examples with an open block": sub(r"^examples = '''", "examples = '''\n```roc\nopen\n"),
        "invalid TOML": good + "\n[broken\n",
        "file larger than 16 KiB": good + "\n# " + "x" * MAX_BYTES + "\n",
    }
    failed = []
    for what, text in mutants.items():
        got = check_text(text.encode())
        print(f"package-toml self-test: {what}: {'fails (good)' if got else 'PASSES (bad)'}{': ' + got[0] if got else ''}")
        if not got:
            failed.append(what)
    work = os.path.join(ROOT, ".tmp", "package-toml")
    os.makedirs(work, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=work) as tmp:
        for what, args in {"stage of a bundle with no source": ["stage", "roc-boink-nothing", tmp]}.items():
            r = subprocess.run([sys.executable, "-I", os.path.abspath(__file__)] + args, capture_output=True, text=True)
            print(f"package-toml self-test: {what}: {'fails (good)' if r.returncode else 'PASSES (bad)'}: {r.stderr.strip()}")
            if r.returncode == 0:
                failed.append(what)
        r = subprocess.run([sys.executable, "-I", os.path.abspath(__file__), "stage", "roc-boink-core", tmp], capture_output=True, text=True)
        if r.returncode or open(os.path.join(tmp, "package.toml")).read() != good:
            failed.append("stage of roc-boink-core")
        print(f"package-toml self-test: stage of roc-boink-core: {'copies and passes (good)' if 'stage of roc-boink-core' not in failed else 'FAILS (bad)'}")
    if failed:
        sys.exit(f"package-toml self-test: {len(failed)} cases are wrong: {failed}")
    print(f"package-toml self-test: pass ({len(mutants) + 1} mutants fail, the good file and its stage pass)")


def main(argv):
    if argv == []:
        check_all()
    elif argv == ["--self-test"]:
        self_test()
    elif len(argv) == 3 and argv[0] == "stage":
        stage(argv[1], argv[2])
    elif len(argv) >= 2 and argv[0] == "check":
        bad = [f"{p}: {b}" for p in argv[1:] for b in check_file(p)]
        for b in bad:
            print(f"package-toml: {b}", file=sys.stderr)
        sys.exit(1 if bad else 0)
    else:
        sys.exit("".join(l[2:] for l in open(os.path.abspath(__file__)).readlines()[1:6]).rstrip())


if __name__ == "__main__":
    main(sys.argv[1:])
