# A release build of tests/live/yard and of tests/live/field with `live` and `keep`, and of a copy with neither: no
# code of packages/live, of the package `save` or of `Kit.keep` is in the first one. The view of the author in
# field/ (`Survey`) is not in it too. And tests/live/mood with and without `DevMode.watch_value!`.
#   python3 -I tests/live/release.py BOINK ROC
import os, re, shutil, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
WORK = os.path.join(ROOT, ".tmp/live-release")
# The order of the types changes some numbers of the code.
MOST = 16
TEXTS = [b"live.rows", b"Yard.rows", b"has no `live`", b"Field.rows", b"Field.shapes", b"of the full speed"]


def cut(text, start, end):
    i = text.index(start)
    return text[:i] + text[text.index(end, i) + len(end) :]


def build(boink, roc, game, name, edit):
    # As deep as tests/live, because the headers have relative paths.
    app = os.path.join(WORK, name)
    shutil.copytree(os.path.join(ROOT, "tests/live", game), app, ignore=shutil.ignore_patterns(".boink"))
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


def compare(boink, roc, game, file, start, end):
    live = build(boink, roc, game, game + "-live", {})
    plain = build(
        boink,
        roc,
        game,
        game + "-plain",
        {
            file: lambda t: re.sub(r"import (live\.Live|save\.Save)\n", "", cut(t, start, end)).replace("List(Live.Part)", "List({ min : { x : F32, z : F32 }, max : { x : F32, z : F32 } })"),
            "app.roc": lambda t: re.sub(r"\t(live|save): .*\n", "", cut(t, "keep : ", "kit)\n\n").replace(", keep }", " }")),
        },
    )
    bad = [f"{game}: the build has the text {t.decode()}" for t in TEXTS if t in live]
    if len(live) - len(plain) > MOST:
        bad.append(f"{game}: {len(live) - len(plain)} bytes more than with no `live`, and at most {MOST} are right")
    print("\n".join(bad) if bad else f"live release: {game} {len(live)} bytes, {len(live) - len(plain)} more than with no `live`")
    return bad


# tests/live/mood, with the line that takes the values and without it.
def compare_mood(boink, roc):
    take = "\t\tDevMode.watch_value!(io, { file: \"Scenery.rows\", schema: Scenery.schema }, take!)\n"
    if take not in open(os.path.join(ROOT, "tests/live/mood/Sky.roc"), encoding="utf-8").read():
        return ["mood: Sky.roc has no `DevMode.watch_value!`"]
    live = build(boink, roc, "mood", "mood-live", {})
    plain = build(boink, roc, "mood", "mood-plain", {"Sky.roc": lambda t: t.replace(take, "")})
    bad = [f"mood: the build has the text {t.decode()}" for t in [b"Scenery.rows", b"devmode."] if t in live]
    if len(live) - len(plain) > MOST:
        bad.append(f"mood: {len(live) - len(plain)} bytes more than with no `watch_value!`, and at most {MOST} are right")
    print("\n".join(bad) if bad else f"live release: mood {len(live)} bytes, {len(live) - len(plain)} more than with no `watch_value!`")
    return bad


def main():
    boink, roc = map(os.path.abspath, sys.argv[1:3])
    shutil.rmtree(WORK, ignore_errors=True)
    os.makedirs(WORK)
    bad = compare(boink, roc, "yard", "Place.roc", "\t\tlive: Live.level(", "\n\t\t}),\n")
    bad += compare(boink, roc, "field", "Walk.roc", "\t\tlive: Live.tables(", "\n\t\t}),\n")
    bad += compare_mood(boink, roc)
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
