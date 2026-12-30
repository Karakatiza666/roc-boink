#!/usr/bin/env python3
"""An app has the license texts of the code in it, and no text of a library that it has not.

    app_licenses.py [--mutants] APP...    APP: a site (dist/), the folder of a program, a .app or an APK

The check reads the files of the app, not the build: LIBRARIES says by which file name or bytes it
finds a library, and which file of `licenses/` must have which texts. A Rust host also holds the
paths of its crates, and boink.md must name each of them with its version. --mutants: the same app
without each of its texts must fail."""
import os
import re
import sys
import zipfile

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../scripts"))
import wgpu_notices  # noqa: E402

OWN = "boink.md"
APACHE = "Apache License"
# (library, the file names that have it, one of these bytes in a native program that has it, its file, texts of
# that file). The wasm of a web app also has the marks of `core`, but its decoders are files.
LIBRARIES = [
    ("Boink, Joy, Zig and Roc", r"", (), OWN, ["Universal Permissive License", "Niclas Åhdén", APACHE, "Copyright (c) Zig contributors", "Richard Feldman", "Rich Felker"]),
    ("the decoders of sounds", r"(boink_audio\.|(^|/)audio\..*decode\.wasm$)", (b"boink:core.Audio.open!.media",), "boink-audio.md", ["Sean Barrett", "David Reid"]),
    ("the decoders of pictures", r"boink_packs\.", (b"boink:core.Asset.open!.media",), "boink-packs.md", ["Sean Barrett"]),
    ("libopus", r"(boink_opus\.|(^|/)audio\..*opus\.wasm$)", (), "boink-opus.md", ["Xiph.Org"]),
    ("wgpu-native", r"wgpu_native\.", (), "wgpu-native.md", ["wgpu-native"]),
    ("SDL", None, (b"SDL_VIDEO_DRIVER",), OWN, ["Sam Lantinga"]),
    # The hosts keep this list in a packed form with no readable text. The DVUI host has SDL, the Blitz host stylo.
    ("the Public Suffix List", None, (b"SDL_VIDEO_DRIVER", b"/stylo-"), OWN, ["Mozilla Public License"]),
]
# A crate that cargo builds from the registry. The crates in the Rust standard library have another path.
CRATE = re.compile(rb"/cargo/registry/src/[^/\x00]+/([A-Za-z0-9_-]+?)-(\d+\.\d+\.\d+[A-Za-z0-9.+-]*)/")


def files_of(app):
    """{path in the app: bytes}, without the assets of the author."""
    if os.path.isfile(app):
        with zipfile.ZipFile(app) as z:
            return {n: z.read(n) for n in z.namelist() if not n.endswith("/")}
    out = {}
    for folder, _, names in os.walk(app):
        for name in names:
            path = os.path.join(folder, name)
            with open(path, "rb") as f:
                out[os.path.relpath(path, app).replace(os.sep, "/")] = f.read()
    return out


def is_code(data):
    return data[:4] in (b"\x7fELF", b"\0asm", b"\xcf\xfa\xed\xfe") or data[:2] == b"MZ"


def split(files):
    """The code of the app, and the files of its licenses/ by name."""
    texts = {}
    for path, data in files.items():
        folder, _, name = path.rpartition("/")
        if folder in ("licenses", "assets/licenses") or folder.endswith("Contents/Resources/licenses"):
            texts[name] = data.decode("utf-8", "replace")
    return {p: d for p, d in files.items() if is_code(d)}, texts


def needs(code):
    """[(library, file, texts)] of an app with this code."""
    out = []
    native = [d for d in code.values() if not d.startswith(b"\0asm")]
    for library, names, marks, file, texts in LIBRARIES:
        by_name = names is not None and any(re.search(names, p) for p in code)
        if by_name or any(m in d for m in marks for d in native):
            out.append((library, file, texts))
    crates = {(n.decode(), v.decode()) for p, d in code.items() if "wgpu_native" not in p for n, v in CRATE.findall(d)}
    return out + [(f"the crate {n} {v}", OWN, [f"| {n} | {v} |"]) for n, v in sorted(crates)]


def problems(code, texts):
    if not code:
        return ["no program and no wasm"]
    bad = []
    wanted = needs(code)
    for library, file, wants in wanted:
        text = texts.get(file)
        if text is None:
            bad.append(f"{library}: no licenses/{file}")
            continue
        for want in wants:
            if not (want in text):
                bad.append(f"{library}: licenses/{file} has no {want!r}")
    if "wgpu-native.md" in texts:
        bad += [f"licenses/wgpu-native.md: {p}" for p in wgpu_notices.check(texts["wgpu-native.md"])]
    listed = {file for _, _, _, file, _ in LIBRARIES}
    bad += [f"licenses/{f}, but the app has not its library" for f in sorted(listed & set(texts) - {file for _, file, _ in wanted})]
    return bad


def mutants(code, texts):
    """The app without one text at a time, for each library in it: the ones that pass."""
    passed = []
    for library, file, wants in needs(code):
        for want in wants:
            if not problems(code, {**texts, file: texts[file].replace(want, "")}):
                passed.append(f"{library}: licenses/{file} without {want!r}")
        if not problems(code, {k: v for k, v in texts.items() if k != file}):
            passed.append(f"{library}: no licenses/{file}")
    for file in {file for _, _, _, file, _ in LIBRARIES} - set(texts):
        if not problems(code, {**texts, file: "a text"}):
            passed.append(f"licenses/{file} with no library")
    return passed


def main(args):
    with_mutants = "--mutants" in args
    failed = 0
    for app in [a for a in args if a != "--mutants"]:
        code, texts = split(files_of(app))
        bad = problems(code, texts)
        if not bad and with_mutants:
            bad = [f"a mutant passes: {m}" for m in mutants(code, texts)]
        name = os.path.basename(app.rstrip("/"))
        if bad:
            failed = 1
            print(f"FAIL licenses of {name}: {len(bad)}: " + "; ".join(bad[:12]))
        else:
            libraries = needs(code)
            crates = sum(1 for n, _, _ in libraries if n.startswith("the crate "))
            print(f"PASS licenses of {name}: {', '.join(n for n, _, _ in libraries if not n.startswith('the crate '))}" + (f", {crates} crates" if crates else "") + f" ({' '.join(sorted(texts))})")
    return failed


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
