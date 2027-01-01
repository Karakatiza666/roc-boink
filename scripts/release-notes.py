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
"tool" row). The macOS and iOS lines are there only when the release directory has the Mac half
(manifest-macos.json, manifest-ios.json); without manifest-macos.json the notes say that the release
has no macOS platform and that the DVUI platform has no arm64mac target. GitHub refuses a release body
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
    bundles = [x["name"] for x in m["files"] if x.get("kind") not in ("tool", "editor", "spec") and not x["name"].endswith(".js")]
    tools = [x for x in m["files"] if x.get("kind") == "tool"]
    if not tools:
        sys.exit(f"release-notes: {manifest_path} has no boink archive (a row of kind \"tool\"; scripts/release-platforms.sh makes them)")
    sums = [(x["sha256"], x["file"]) for x in tools]
    editors = [x["file"] for x in m["files"] if x.get("kind") == "editor"]
    specs = [x["file"] for x in m["files"] if x.get("kind") == "spec"]
    urls = {x["url"]: x["name"] for x in m["files"] if "url" in x}
    # The halves that the Mac makes. A release without the Mac half has neither (docs/RELEASING.md).
    halves = {}
    for half in ("macos", "ios"):
        path = os.path.join(rel, f"manifest-{half}.json")
        if os.path.isfile(path):
            with open(path) as f:
                halves[half] = json.load(f)
            urls.update({x["url"]: x["name"] for x in halves[half].get("files", []) if "url" in x})
    has_macos, has_ios = "macos" in halves, "ios" in halves
    heads = sorted(glob.glob(os.path.join(rel, "header*.roc")), key=lambda p: (os.path.basename(p) != "header.roc", p))
    if not heads:
        sys.exit(f"release-notes: {rel} has no header*.roc (scripts/release.sh makes header.roc)")
    owner_repo = repo.split("github.com/", 1)[-1]
    names = ", ".join(f"`{b}`" for b in bundles)
    new_platforms = "|".join(["web", "blitz", "dvui"] + (["macos"] if has_macos else []) + ["android"] + (["ios"] if has_ios else []))
    dev_hosts = "web, Blitz, DVUI and macOS" if has_macos else "web, Blitz and DVUI"
    dev_restart = "Blitz, DVUI and macOS" if has_macos else "Blitz and DVUI"
    dev_phone = "`boink dev --host=android` and `--host=ios` do the same for a phone app on an emulator, a phone or the iOS simulator" if has_ios else "`boink dev --host=android` does the same for a phone app on an emulator or a phone"
    sizes = "`manifest.json` and `manifest-macos.json` give" if has_macos else "`manifest.json` gives"
    lines = [
        f"Boink {version}, the Shpadoinkle architecture in Roc (roc {m['roc']}).",
        "",
        f"The full list of changes is in [CHANGELOG.md]({repo}/blob/{version}/CHANGELOG.md).",
        "",
        "## Install",
        "",
        f"- Install boink: `tln tool install {owner_repo}/boink@{version} --roc pinned` (tln 0.0.5 or later), or take the `boink` archive of your system (below).",
        f"- New app: `boink new my-app --platform {new_platforms}`, then `cd my-app && boink build`; `boink dev` builds and watches while you work, on {dev_hosts}: web reloads the page, and {dev_restart} restart the app with the model kept; {dev_phone}.",
        f"- Android: an app needs the Android SDK, the NDK {ANDROID_NDK} and a JDK 21 to become an APK ([the steps]({repo}/blob/{version}/docs/DEVELOPING.md#an-android-app)).",
        "",
        "## App headers",
        "",
        "Put a header at the top of `app.roc`; `boink new` writes one for you.",
        "",
        *[header_line(h, urls) for h in heads],
        f"- `urls.txt` lists the URL of every bundle; {sizes} their sha256 and size.",
        "",
        "## Downloads",
        "",
        "A user takes two things: the URL of the platform bundle, in the app header (Roc downloads it), and the `boink` archive of their system. Nothing is copied into a project.",
        "",
        f"- Roc bundles (`NAME-HASH.tar.zst`): {names}.",
        f"- `roc-boink-runtime.js`: the browser runtime, with its add-ons and the files that they load ([the list]({repo}/blob/{version}/docs/RELEASING.md#the-browser-files)), with `LICENSE`, `THIRD_PARTY_NOTICES.md`, `licenses-joy-LICENSE` and `licenses-joy-README.md`.",
        "- `boink` archives, one for each system (`bin/boink`, or `bin/boink.exe` on Windows; the sha256 are below): " + ", ".join(f"`{f}`" for _, f in sums) + ".",
        *([f"- The spec stages of `boink test` (the web specs, and the spec hosts of Blitz, DVUI, macOS and Android): " + ", ".join(f"`{f}`" for f in specs) + " (boink downloads the ones it needs; you do not)."] if specs else []),
        *[f"- VS Code: `{f}` (`code --install-extension {f}`); it runs the boink of this release by default." for f in editors],
        *(["- iOS: the platform bundle `roc-boink-ios` (in `manifest-ios.json`, header `header-ios.roc`): unsigned libraries for the arm64 simulator and arm64 devices, and `ios/ios.sh`, which links an app. It needs a Mac with Xcode 26 or newer; `boink dev --host=ios app.roc` runs the app in the simulator."] if has_ios else []),
        *(["- macOS (Apple silicon): the platform bundle `roc-boink-macos` (`NAME-HASH.tar.zst`, in `manifest-macos.json`). Apps run on macOS 15 or later; linking needs no Xcode and no Command Line Tools. `boink` for macOS is the aarch64-macos archive."] if has_macos
          else [f"- This release has no macOS platform{'' if has_ios else ' and no iOS platform'}, and the DVUI platform has no arm64mac target. On a Mac, the aarch64-macos `boink` archive builds web apps."]),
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
