# A release build of tests/live/yard with `live` and `keep`, and of a copy with neither: no code of
# packages/live, of the package `save` or of `Kit.keep` is in the first one.
#   python3 -I tests/live/release.py BOINK ROC
import os, re, shutil, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
WORK = os.path.join(ROOT, ".tmp/live-release")
# The order of the types changes some numbers of the code.
MOST = 16
TEXTS = [b"live.rows", b"Yard.rows", b"has no `live`"]


def cut(text, start, end):
    i = text.index(start)
    return text[:i] + text[text.index(end, i) + len(end) :]


def build(boink, roc, name, edit):
    # As deep as tests/live, because the headers have relative paths.
    app = os.path.join(WORK, name)
    shutil.copytree(os.path.join(ROOT, "tests/live/yard"), app, ignore=shutil.ignore_patterns(".boink"))
    for file, change in edit.items():
        path = os.path.join(app, file)
        with open(path, encoding="utf-8") as f:
            text = f.read()
        with open(path, "w", encoding="utf-8") as f:
            f.write(change(text))
    out = os.path.join(WORK, name + ".wasm")
    done = subprocess.run([boink, "build", "--roc=" + roc, "--opt=size", "--target=wasm32", "--output=" + out, os.path.join(app, "app.roc")], capture_output=True, text=True, timeout=900)
    if not os.path.exists(out):
        sys.exit(f"live release: {name} does not build, exit {done.returncode}\n{done.stdout}{done.stderr}")
    with open(out, "rb") as f:
        return f.read()


def main():
    boink, roc = map(os.path.abspath, sys.argv[1:3])
    shutil.rmtree(WORK, ignore_errors=True)
    os.makedirs(WORK)
    live = build(boink, roc, "live", {})
    plain = build(
        boink,
        roc,
        "plain",
        {
            "Place.roc": lambda t: cut(t, "\t\tlive: Live.level(", "\n\t\t}),\n").replace("import live.Live\n", "").replace("import save.Save\n", ""),
            "app.roc": lambda t: re.sub(r"\t(live|save): .*\n", "", cut(t, "keep : ", "kit)\n\n").replace(", keep }", " }")),
        },
    )
    bad = [f"the build has the text {t.decode()}" for t in TEXTS if t in live]
    if len(live) - len(plain) > MOST:
        bad.append(f"{len(live) - len(plain)} bytes more than with no `live`, and at most {MOST} are right")
    print("\n".join(bad) if bad else f"live release: {len(live)} bytes, {len(live) - len(plain)} more than with no `live`")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
