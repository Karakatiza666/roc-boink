#!/usr/bin/env python3
"""The notes of a GitHub release (docs/RELEASING.md, step 5), made from the release directories.

  python3 -I scripts/release-notes.py VERSION [DIST_DIR [OUT]]   write the notes (DIST_DIR dist, OUT .tmp/notes-VERSION.md)
  python3 -I scripts/release-notes.py --check FILE               check a notes file

The notes are short: the release in one line, a link to CHANGELOG.md at the tag, the install lines
(tln, `boink new` for each platform, and the Android requirements), the app headers (one line for each header*.roc of the release directory, made
from the file: its platform and packages by the bundle names of the manifests), and
the downloads: the two things a user takes (a platform URL for the app header, and the boink archive
of their system), the bundle names of dist/VERSION/manifest.json, the runtime and its license files,
the VS Code extension (its "editor" row of the manifest), and the sha256 of each boink archive (its
"tool" row). GitHub refuses a release body
over 125,000 characters; both forms fail with a message when the notes are over it."""
import glob
import json
import os
import re
import sys

CAP = 125000
# The NDK that the Android build uses (scripts/release-android.sh, build.zig).
ANDROID_NDK = "27.2.12479018"


def check(text, where):
    if len(text) > CAP:
        sys.exit(f"release-notes: {where} is {len(text)} characters, over the {CAP} of a GitHub release body; make it shorter")


ENTRY = re.compile(r'(\w+)\s*:\s*(platform\s+)?"([^"]+)"')


def natural(items):
    q = [f"`{i}`" for i in items]
    return q[0] if len(q) == 1 else " and ".join(q) if len(q) == 2 else ", ".join(q[:-1]) + " and " + q[-1]


def header_line(path, names):
    """The line of one header*.roc: its platform and packages, by bundle name."""
    name = os.path.basename(path)
    with open(path, encoding="utf-8") as f:
        body = "".join(l for l in f if not l.lstrip().startswith("#"))
    platform, packages, pinned = None, [], False
    for key, is_platform, url in ENTRY.findall(body):
        if key == "roc":
            pinned = True
            continue
        if url not in names:
            sys.exit(f"release-notes: {name} names {url}, which is not a row of the manifest")
        if is_platform:
            platform = names[url]
        else:
            packages.append(names[url])
    if platform is None:
        sys.exit(f"release-notes: {name} has no platform entry (`key: platform \"URL\"`)")
    if not pinned:
        sys.exit(f"release-notes: {name} has no roc entry (`roc: \"nightly-...\"`, the Roc pin)")
    pk = f", packages {natural(packages)}" if packages else ""
    return f"- `{name}`: platform `{platform}`{pk}."


def notes(version, dist):
    rel = os.path.join(dist, version)
    manifest_path = os.path.join(rel, "manifest.json")
    if not os.path.isfile(manifest_path):
        sys.exit(f"release-notes: {manifest_path} is missing (step 2 of docs/RELEASING.md makes it)")
    with open(manifest_path) as f:
        m = json.load(f)
    if m.get("version") != version:
        sys.exit(f"release-notes: {manifest_path} is for version {m.get('version')!r}, not {version!r}")
    base = m["base_url"]
    suffix = f"/releases/download/{version}"
    if not base.endswith(suffix):
        sys.exit(f"release-notes: base_url {base!r} does not end with {suffix!r}")
    repo = base[: -len(suffix)]
    bundles = [x["name"] for x in m["files"] if x.get("kind") not in ("tool", "editor") and not x["name"].endswith(".js")]
    tools = [x for x in m["files"] if x.get("kind") == "tool"]
    if not tools:
        sys.exit(f"release-notes: {manifest_path} has no boink archive (a row of kind \"tool\"; scripts/release-platforms.sh makes them)")
    sums = [(x["sha256"], x["file"]) for x in tools]
    editors = [x["file"] for x in m["files"] if x.get("kind") == "editor"]
    urls = {x["url"]: x["name"] for x in m["files"] if "url" in x}
    # The halves that the Mac makes.
    for half in ("manifest-macos.json", "manifest-ios.json"):
        path = os.path.join(rel, half)
        if os.path.isfile(path):
            with open(path) as f:
                urls.update({x["url"]: x["name"] for x in json.load(f).get("files", []) if "url" in x})
    heads = sorted(glob.glob(os.path.join(rel, "header*.roc")), key=lambda p: (os.path.basename(p) != "header.roc", p))
    if not heads:
        sys.exit(f"release-notes: {rel} has no header*.roc (scripts/release.sh makes header.roc)")
    owner_repo = repo.split("github.com/", 1)[-1]
    names = ", ".join(f"`{b}`" for b in bundles)
    lines = [
        f"Boink {version}, the Shpadoinkle architecture in Roc (roc {m['roc']}).",
        "",
        f"The full list of changes is in [CHANGELOG.md]({repo}/blob/{version}/CHANGELOG.md).",
        "",
        "## Install",
        "",
        f"- Install boink: `tln tool install {owner_repo}/boink@{version} --roc pinned` (tln 0.0.5 or later), or take the `boink` archive of your system (below).",
        "- New app: `boink new my-app --platform web|blitz|dvui|macos|android|ios`, then `cd my-app && boink build app.roc`; `boink dev app.roc` builds and watches while you work, on web, Blitz, DVUI and macOS: web reloads the page, and Blitz, DVUI and macOS restart the app with the model kept; `boink dev --host=android app.roc` and `--host=ios` do the same for a phone app on an emulator, a phone or the iOS simulator.",
        f"- Android: an app needs the Android SDK, the NDK {ANDROID_NDK} and a JDK 21 to become an APK ([the steps]({repo}/blob/{version}/docs/DEVELOPING.md#an-android-app)).",
        "",
        "## App headers",
        "",
        "Put a header at the top of `app.roc`; `boink new` writes one for you.",
        "",
        *[header_line(h, urls) for h in heads],
        "- `urls.txt` lists the URL of every bundle; `manifest.json` and `manifest-macos.json` give their sha256 and size.",
        "",
        "## Downloads",
        "",
        "A user takes two things: the URL of the platform bundle, in the app header (Roc downloads it), and the `boink` archive of their system. Nothing is copied into a project.",
        "",
        f"- Roc bundles (`NAME-HASH.tar.zst`): {names}.",
        "- `roc-boink-runtime.js`: the browser runtime, with its add-ons `roc-boink-router.js` (the router), `roc-boink-pointer.js` (pointer capture, pointer lock, long press, the samples of a move) `roc-boink-stream.js` (HTTP transfers, `Http.open!`) `roc-boink-locks.js` (`io.exclusive!`), `roc-boink-gpu.js` (GPU compute, `core.GpuDevice` and `core.Gpu`), `roc-boink-game.js` (the frame loop of `core.Frame` and the GPU command list), `roc-boink-send.js` (`Gpu.send!`), `roc-boink-render.js` (drawing, `core.Render`, samplers and `Target` surfaces), `roc-boink-controls.js` (the keys and the pointer of a game, `core.Controls`), `roc-boink-devices.js` (gamepads, touches and `core.Facts`), `roc-boink-assets.js` (`core.Asset`), `roc-boink-pictures.js` (the pictures and mip levels of `core.Asset`), `roc-boink-packs.js` (its packed slices), `roc-boink-blocks.js` (its packed pictures as GPU blocks), `roc-boink-text.js` (`core.TextRaster`), `roc-boink-audio.js` (`core.Audio`), `roc-boink-saves.js` (`core.Saves`), `roc-boink-tape.js` (the recorder of `core.Tape`, which the page loads before `mount`) and `roc-boink-jobs.js` (`core.Worker`) (a hand-written page passes them as the mount option `addons: { router: () => import('./roc-boink-router.js'), pointer: () => import('./roc-boink-pointer.js'), stream: () => import('./roc-boink-stream.js'), locks: () => import('./roc-boink-locks.js'), gpu: () => import('./roc-boink-gpu.js'), jobs: () => import('./roc-boink-jobs.js'), game: () => import('./roc-boink-game.js'), send: () => import('./roc-boink-send.js'), render: () => import('./roc-boink-render.js'), controls: () => import('./roc-boink-controls.js'), devices: () => import('./roc-boink-devices.js'), assets: () => import('./roc-boink-assets.js'), pictures: () => import('./roc-boink-pictures.js'), packs: () => import('./roc-boink-packs.js'), blocks: () => import('./roc-boink-blocks.js'), text: () => import('./roc-boink-text.js'), audio: () => import('./roc-boink-audio.js'), saves: () => import('./roc-boink-saves.js') }`), with `LICENSE`, `THIRD_PARTY_NOTICES.md`, `licenses-joy-LICENSE` and `licenses-joy-README.md`.",
        "- `boink` archives, one for each system (`bin/boink`, or `bin/boink.exe` on Windows; the sha256 are below): " + ", ".join(f"`{f}`" for _, f in sums) + ".",
        *[f"- VS Code: `{f}` (`code --install-extension {f}`); it runs the boink of this release by default." for f in editors],
        "- iOS: the platform bundle `roc-boink-ios` (in `manifest-ios.json`, header `header-ios.roc`): unsigned libraries for the arm64 simulator and arm64 devices, and `ios/ios.sh`, which links an app. It needs a Mac with Xcode 26 or newer; `boink dev --host=ios app.roc` runs the app in the simulator.",
        f"- macOS (Apple silicon): the platform bundle `roc-boink-macos` (`NAME-HASH.tar.zst`, in `manifest-macos.json`). Apps run on macOS 15 or later; linking needs no Xcode and no Command Line Tools. `boink` for macOS is the aarch64-macos archive.",
        "- `SHA256SUMS` has the sha256 of every file of the release.",
        "",
        "```",
        *[f"{h}  {n}" for h, n in sums],
        "```",
        "",
    ]
    return "\n".join(lines)


def main(argv):
    if len(argv) == 3 and argv[1] == "--check":
        with open(argv[2], encoding="utf-8") as f:
            text = f.read()
        check(text, argv[2])
        print(f"release-notes: {argv[2]} is {len(text)} characters, within {CAP}")
        return
    if not 2 <= len(argv) <= 4 or argv[1].startswith("-"):
        sys.exit(__doc__)
    version = argv[1]
    dist = argv[2] if len(argv) > 2 else "dist"
    out = argv[3] if len(argv) > 3 else f".tmp/notes-{version}.md"
    text = notes(version, dist)
    check(text, "the notes")
    os.makedirs(os.path.dirname(os.path.abspath(out)), exist_ok=True)
    with open(out, "w", encoding="utf-8") as f:
        f.write(text)
    print(f"release-notes: {out}, {len(text)} characters")


main(sys.argv)
