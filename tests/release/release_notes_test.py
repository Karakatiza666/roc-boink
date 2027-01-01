#!/usr/bin/env python3
"""scripts/release-notes.py makes short notes under GitHub's cap and fails over it.
Run from the repo root: python3 -I tests/release/release_notes_test.py [SCRIPT]
The input is the fixture tests/release/notes-fixture (a fake manifest with four boink archive rows and an editor row, and three headers):
a release without the Mac half; mac_halves adds manifest-macos.json and manifest-ios.json to a copy. Without
SCRIPT it also runs the mutant that has no cap check, and wants that run to fail."""
import hashlib
import json
import os
import shutil
import subprocess
import sys

ROOT = os.getcwd()
FIXTURE = os.path.join(ROOT, "tests/release/notes-fixture/release-dirs")
WORK = os.path.join(ROOT, ".tmp/release-notes-test")
CAP = 125000
fails = 0


def check(name, ok, detail=""):
    global fails
    fails += not ok
    print(f"[release-notes-test] {'ok' if ok else 'FAIL'}: {name}" + ("" if ok else f": {detail}"))


def sha(path):
    return hashlib.sha256(open(path, "rb").read()).hexdigest()


def run(script, *args):
    return subprocess.run([sys.executable, "-I", script, *args], cwd=ROOT, capture_output=True, text=True, timeout=60)


def dist_copy(name):
    """A copy of the fixture under WORK, as DIST_DIR; returns (dist, release directory)."""
    d = os.path.join(WORK, name)
    shutil.rmtree(d, ignore_errors=True)
    shutil.copytree(FIXTURE, d)
    return d, os.path.join(d, "9.9.9")


def edit(path, old, new):
    text = open(path).read()
    open(path, "w").write(text.replace(old, new))


def negatives(script):
    out = os.path.join(WORK, "neg.md")
    d, rel = dist_copy("neg-url")
    h = os.path.join(rel, "header-blitz.roc")
    edit(h, "fake-core-AAAA", "gone-ZZZZ")
    r = run(script, "9.9.9", d, out)
    check("a header URL that is not in the manifest fails", r.returncode != 0 and "header-blitz.roc" in r.stderr and "gone-ZZZZ" in r.stderr, r.stderr.strip())
    d, rel = dist_copy("neg-none")
    for f in os.listdir(rel):
        if f.startswith("header"):
            os.remove(os.path.join(rel, f))
    r = run(script, "9.9.9", d, out)
    check("a release directory with no header fails", r.returncode != 0 and "no header*.roc" in r.stderr, r.stderr.strip())
    d, rel = dist_copy("neg-platform")
    h = os.path.join(rel, "header-dvui.roc")
    edit(h, "platform ", "")
    r = run(script, "9.9.9", d, out)
    check("a header without a platform entry fails", r.returncode != 0 and "header-dvui.roc" in r.stderr and "no platform entry" in r.stderr, r.stderr.strip())
    d, rel = dist_copy("neg-pin")
    h = os.path.join(rel, "header-blitz.roc")
    edit(h, '\troc: "nightly-2000-01-01-abcdef0",\n', "")
    r = run(script, "9.9.9", d, out)
    check("a header without the roc pin fails", r.returncode != 0 and "header-blitz.roc" in r.stderr and "no roc entry" in r.stderr, r.stderr.strip())


def ios_half(script):
    """header-ios.roc names URLs of manifest-ios.json, which the Mac job makes."""
    d, rel = dist_copy("ios-half")
    out = os.path.join(WORK, "ios.md")
    base = "https://example.invalid/ios/"
    rows = [{"name": n, "url": base + n} for n in ("fake-ios", "fake-mobile")]
    json.dump({"files": rows}, open(os.path.join(rel, "manifest-ios.json"), "w"))
    open(os.path.join(rel, "header-ios.roc"), "w").write('app [Model, main] {\n\tpf: platform "%sfake-ios",\n\tmobile: "%sfake-mobile",\n\troc: "nightly-2000-01-01-abcdef0",\n}\n' % (base, base))
    r = run(script, "9.9.9", d, out)
    text = open(out, encoding="utf-8").read() if r.returncode == 0 else ""
    check("the header of the iOS half is read with manifest-ios.json", "- `header-ios.roc`: platform `fake-ios`, packages `fake-mobile`." in text, r.stderr.strip())


NEW_LINE_MAC = "- New app: `boink new my-app --platform web|blitz|dvui|macos|android|ios`, then `cd my-app && boink build`; `boink dev` builds and watches while you work, on web, Blitz, DVUI and macOS: web reloads the page, and Blitz, DVUI and macOS restart the app with the model kept; `boink dev --host=android` and `--host=ios` do the same for a phone app on an emulator, a phone or the iOS simulator."


def mac_halves(script):
    """With manifest-macos.json and manifest-ios.json the notes have the macOS and iOS lines."""
    d, rel = dist_copy("mac-halves")
    out = os.path.join(WORK, "mac.md")
    for half in ("macos", "ios"):
        json.dump({"files": [{"name": f"roc-boink-{half}", "url": f"https://example.invalid/{half}/roc-boink-{half}"}]}, open(os.path.join(rel, f"manifest-{half}.json"), "w"))
    r = run(script, "9.9.9", d, out)
    text = open(out, encoding="utf-8").read() if r.returncode == 0 else ""
    for w in [NEW_LINE_MAC, "- macOS (Apple silicon): the platform bundle `roc-boink-macos`", "- iOS: the platform bundle `roc-boink-ios`",
              "`manifest.json` and `manifest-macos.json` give their sha256 and size"]:
        check(f"with the Mac half, the notes hold {w[:50]!r}", w in text, r.stderr.strip() or "missing")
    check("with the Mac half, no line says that the release has no macOS platform", "no macOS platform" not in text, "it is there")


def suite(script):
    os.makedirs(WORK, exist_ok=True)
    out = os.path.join(WORK, "notes.md")
    if os.path.exists(out):
        os.remove(out)
    r = run(script, "9.9.9", FIXTURE, out)
    check("the notes are made from the fixture", r.returncode == 0 and os.path.isfile(out), r.stderr.strip())
    if not os.path.isfile(out):
        return
    text = open(out, encoding="utf-8").read()
    check("the notes are short", 0 < len(text) < 5000 and len(text) < CAP, str(len(text)))
    tools = ["x86_64-linux", "aarch64-linux", "x86_64-windows", "aarch64-macos"]
    rows = {f["file"]: f["sha256"] for f in json.load(open(os.path.join(FIXTURE, "9.9.9/manifest.json")))["files"] if f.get("kind") == "tool"}
    want = [
        "Boink 9.9.9",
        "roc nightly-2000-01-01-abcdef0",
        "https://github.com/example/repo/blob/9.9.9/CHANGELOG.md",
        "- `header.roc`: platform `fake-web`, packages `fake-core`.",
        "- `header-blitz.roc`: platform `fake-blitz`, packages `fake-core`.",
        "- `header-dvui.roc`: platform `fake-dvui-platform`, packages `fake-core` and `fake-dvui`.",
        "- Install boink: `tln tool install example/repo/boink@9.9.9 --roc pinned` (tln 0.0.5 or later)",
        "- New app: `boink new my-app --platform web|blitz|dvui|android`, then `cd my-app && boink build`; `boink dev` builds and watches while you work, on web, Blitz and DVUI: web reloads the page, and Blitz and DVUI restart the app with the model kept; `boink dev --host=android` does the same for a phone app on an emulator or a phone.",
        "- Android: an app needs the Android SDK, the NDK 27.2.12479018 and a JDK 21 to become an APK ([the steps](https://github.com/example/repo/blob/9.9.9/docs/DEVELOPING.md#an-android-app)).",
        "`fake-core`, `fake-web`",
        "`roc-boink-runtime.js`",
        "- This release has no macOS platform and no iOS platform, and the DVUI platform has no arm64mac target.",
        "`manifest.json` gives their sha256 and size",
        "the URL of the platform bundle",
        "- VS Code: `boink-vscode-9.9.9.vsix` (`code --install-extension boink-vscode-9.9.9.vsix`)",
        *[f"`boink-9.9.9-{t}.tar.gz`" for t in tools],
        *[f"{rows[f'boink-9.9.9-{t}.tar.gz']}  boink-9.9.9-{t}.tar.gz" for t in tools],
    ]
    for w in want:
        check(f"the notes hold {w[:50]!r}", w in text, "missing")
    check("without the Mac half, no macOS or iOS bundle is named", "roc-boink-macos" not in text and "roc-boink-ios" not in text and "manifest-macos" not in text, "one is named")
    check("no SDK archive in the notes", "-sdk" not in text.lower() and "roc-boink-blitz-9.9.9" not in text, "an SDK is named")
    check("one web header (one web URL)", "header-templates" not in text, "header-templates.roc is named")
    heads = [l.split("`")[1] for l in text.splitlines() if l.startswith("- `header")]
    check("the headers are listed in order", heads == ["header.roc", "header-blitz.roc", "header-dvui.roc"], str(heads))
    check("a comment line is not an entry", "not-a-row" not in text, "a comment URL is read")
    negatives(script)
    ios_half(script)
    mac_halves(script)
    bundles = [l for l in text.splitlines() if l.startswith("- Roc bundles")][0]
    check("the extension is not a bundle name", "vsix" not in bundles and "boink-vscode" not in bundles, bundles)
    check("the runtime is not a bundle name", "runtime" not in bundles, bundles)
    r = run(script, "--check", out)
    check("--check passes the notes", r.returncode == 0, r.stderr.strip())
    big = os.path.join(WORK, "big.md")
    open(big, "w", encoding="utf-8").write("x" * (CAP + 1))
    r = run(script, "--check", big)
    check("--check fails a notes file over the cap", r.returncode != 0 and str(CAP) in r.stderr, f"exit {r.returncode}, {r.stderr.strip()!r}")
    edge = os.path.join(WORK, "edge.md")
    open(edge, "w", encoding="utf-8").write("x" * CAP)
    check("--check passes a notes file of exactly the cap", run(script, "--check", edge).returncode == 0)
    r = run(script, "9.9.8", FIXTURE, out)
    check("a version without a release directory fails", r.returncode != 0 and "missing" in r.stderr, r.stderr.strip())


if len(sys.argv) > 1:
    suite(sys.argv[1])
else:
    suite("scripts/release-notes.py")
    src = open(os.path.join(ROOT, "scripts/release-notes.py")).read()
    guard = "    if len(text) > CAP:\n"
    assert guard in src
    mutant = os.path.join(WORK, "release-notes-nocap.py")
    open(mutant, "w").write(src.replace(guard, "    if False:\n"))
    r = subprocess.run([sys.executable, "-I", __file__, mutant], cwd=ROOT, capture_output=True, text=True, timeout=120)
    check("the mutant without the cap check fails this test", r.returncode != 0, "it passed")
print(f"[release-notes-test] {'pass' if fails == 0 else f'fail: {fails}'}")
sys.exit(1 if fails else 0)
