# A release build holds nothing of `live`: tests/live/yard and tests/live/field give the same program as a copy
# that does not import packages/live and `save`, has `live: Off`, and writes out the empty value of `Kit.keep`. The view of
# the author in field/ (`Survey`) is not in it too. And tests/live/mood gives the same program with and without
# `DevMode.watch_value!`. The same program: tests/keep/wasm_same.py finds no other type, import, export, function, call,
# constant or data. Only the order of the functions can differ, because Roc orders them by the text of the app.
#   python3 -I tests/live/release.py BOINK ROC
import os, re, shutil, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
WORK = os.path.join(ROOT, ".tmp/live-release")
# The value of `Kit.keep` in a release.
KEEP = 'keep : Ctx.Keep(Model)\nkeep = { save: |_| Err(""), load: |_, _| Err("") }\n\n'
TEXTS = [b"live.rows", b"Yard.rows", b"has no `live`", b"Field.rows", b"Field.shapes", b"of the full speed"]


def swap(text, start, end, new):
    i = text.index(start)
    return text[:i] + new + text[text.index(end, i) + len(end) :]


def is_same(a, b):
    done = subprocess.run([sys.executable, "-I", os.path.join(ROOT, "tests/keep/wasm_same.py"), a, b], capture_output=True, text=True, timeout=300)
    return done.returncode == 0, (done.stdout + done.stderr).strip()


# What is wrong when two builds are not the same program.
def differ(game):
    live, plain = (os.path.join(WORK, f"{game}-{part}.wasm") for part in ("live", "plain"))
    same, why = is_same(live, plain)
    if same:
        print(f"live release: {game} is the same program as its copy, {os.path.getsize(live)} bytes")
        return []
    return [f"{game}: the release is another program than its copy, {os.path.getsize(live)} and {os.path.getsize(plain)} bytes: {why}"]


def leb(n):
    out = b""
    while n > 127:
        out, n = out + bytes([n & 127 | 128]), n >> 7
    return out + bytes([n])


def unleb(b, i):
    n = shift = 0
    while True:
        n, shift, i = n | (b[i] & 127) << shift, shift + 7, i + 1
        if b[i - 1] < 128:
            return n, i


# `is_same` has to see one more constant text, one more call in the largest function, and one more export.
def faults(game):
    with open(os.path.join(WORK, game + "-live.wasm"), "rb") as f:
        whole = f.read()
    parts, i = [], 8
    while i < len(whole):
        size, start = unleb(whole, i + 1)
        parts.append((whole[i], whole[start : start + size]))
        i = start + size

    def one_more(body, entry):
        count, i = unleb(body, 0)
        return leb(count + 1) + body[i:] + entry

    def with_call(body):
        count, i = unleb(body, 0)
        code = []
        for _ in range(count):
            size, start = unleb(body, i)
            code.append(body[start : start + size])
            i = start + size
        most = max(range(count), key=lambda n: len(code[n]))
        # Before its last byte, the `end`.
        code[most] = code[most][:-1] + b"\x10\x00\x0b"
        return leb(count) + b"".join(leb(len(c)) + c for c in code)

    kinds = {
        "text": {11: lambda b: one_more(b, b"\x00\x41\x00\x0b\x04live"), 12: lambda b: leb(unleb(b, 0)[0] + 1)},
        "call": {10: with_call},
        "export": {7: lambda b: one_more(b, b"\x04live\x00\x00")},
    }
    bad = []
    for kind, change in kinds.items():
        path = os.path.join(WORK, f"{game}-{kind}.wasm")
        with open(path, "wb") as f:
            f.write(whole[:8] + b"".join(bytes([n]) + leb(len(b)) + b for n, b in ((n, change.get(n, lambda b: b)(b)) for n, b in parts)))
        same, why = is_same(path, os.path.join(WORK, game + "-live.wasm"))
        if same or "differ" not in why:
            bad.append(f"{game}: one more {kind} in the release is not seen: {why or 'the same program'}")
    return bad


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
    build(
        boink,
        roc,
        game,
        game + "-plain",
        {
            file: lambda t: re.sub(r"import (live\.Live|save\.Save)\n", "", swap(t, start, end, "\t\tlive: Off,\n")).replace("List(Live.Part)", "List({ min : { x : F32, z : F32 }, max : { x : F32, z : F32 } })"),
            "app.roc": lambda t: re.sub(r"\t(live|save): .*\n", "", swap(t, "keep : ", "kit)\n\n", KEEP)),
        },
    )
    bad = [f"{game}: the build has the text {t.decode()}" for t in TEXTS if t in live]
    return bad + differ(game)


# tests/live/mood, with the line that takes the values and without it.
def compare_mood(boink, roc):
    take = "\t\tDevMode.watch_value!(io, { file: \"Scenery.rows\", schema: Scenery.schema }, |task, bytes| task.write!(|sky| sky.with_rows(bytes)))\n"
    if take not in open(os.path.join(ROOT, "tests/live/mood/Sky.roc"), encoding="utf-8").read():
        return ["mood: Sky.roc has no `DevMode.watch_value!`"]
    live = build(boink, roc, "mood", "mood-live", {})
    build(boink, roc, "mood", "mood-plain", {"Sky.roc": lambda t: t.replace(take, "")})
    bad = [f"mood: the build has the text {t.decode()}" for t in [b"Scenery.rows", b"devmode."] if t in live]
    return bad + differ("mood")


def main():
    boink, roc = map(os.path.abspath, sys.argv[1:3])
    shutil.rmtree(WORK, ignore_errors=True)
    os.makedirs(WORK)
    bad = compare(boink, roc, "yard", "Place.roc", "\t\tlive: Live.level(", "\n\t\t}),\n")
    bad += compare(boink, roc, "field", "Walk.roc", "\t\tlive: Live.tables(", "\n\t\t}),\n")
    bad += compare_mood(boink, roc)
    bad += faults("yard")
    sys.exit("\n".join(bad) if bad else 0)


if __name__ == "__main__":
    main()
