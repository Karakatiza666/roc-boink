#!/usr/bin/env python3
"""The notes of a GitHub release (docs/RELEASING.md, step 5), made from the release directories.

  python3 -I scripts/release-notes.py VERSION [DIST_DIR [OUT]]   write the notes (DIST_DIR dist, OUT .tmp/notes-VERSION.md)
  python3 -I scripts/release-notes.py --check FILE               check a notes file

The notes are short: the release in one line, a link to CHANGELOG.md at the tag, the app headers, and
the downloads: the two things a user takes (a platform URL for the app header, and the boink archive
of their system), the bundle names of dist/VERSION/manifest.json, the runtime and its license files,
the VS Code extension (its "editor" row of the manifest), and the sha256 of each boink archive (its
"tool" row). GitHub refuses a release body
over 125,000 characters; both forms fail with a message when the notes are over it."""
import json
import os
import sys

CAP = 125000


def check(text, where):
    if len(text) > CAP:
        sys.exit(f"release-notes: {where} is {len(text)} characters, over the {CAP} of a GitHub release body; make it shorter")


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
    names = ", ".join(f"`{b}`" for b in bundles)
    lines = [
        f"Boink {version}, the Shpadoinkle architecture in Roc (roc {m['roc']}).",
        "",
        f"The full list of changes is in [CHANGELOG.md]({repo}/blob/{version}/CHANGELOG.md).",
        "",
        "## App headers",
        "",
        "- `header.roc`: a web app, hand-written or with `.boink` templates (platform `roc-boink-web`, packages `roc-boink-core` and `roc-boink-html`). `roc build` makes the production build; `boink dev` and `boink check` use the check and dev platforms of the same bundle.",
        "- `urls.txt` lists the URL of every bundle; `manifest.json` and `manifest-macos.json` give their sha256 and size.",
        "",
        "## Downloads",
        "",
        "A user takes two things: the URL of the platform bundle, in the app header (Roc downloads it), and the `boink` archive of their system. Nothing is copied into a project.",
        "",
        f"- Roc bundles (`NAME-HASH.tar.zst`): {names}.",
        "- `roc-boink-runtime.js`: the browser runtime, with `LICENSE`, `THIRD_PARTY_NOTICES.md`, `licenses-joy-LICENSE` and `licenses-joy-README.md`.",
        "- `boink` archives, one for each system (`bin/boink`, or `bin/boink.exe` on Windows; the sha256 are below): " + ", ".join(f"`{f}`" for _, f in sums) + ".",
        *[f"- VS Code: `{f}` (`code --install-extension {f}`); it runs the boink of this release by default." for f in editors],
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
