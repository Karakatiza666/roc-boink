#!/usr/bin/env python3
"""NOTICES.md of a platform: the license texts of the code that each app of the platform has in it.
`boink build`, apk.sh and ios.sh put the file into each app as `licenses/boink.md`. The libraries that
only some apps have (asset packs, sounds, wgpu-native) have files of their own beside it.

    app-notices.py --write                  write platforms/P/NOTICES.md for each P of COMMITTED
    app-notices.py --check                  write nothing, fail when one of these files differs
    app-notices.py --stage PLATFORM STAGE   write STAGE/NOTICES.md for a release bundle. The hosts of
                                            LISTED link many libraries, so the file also has the
                                            stage's THIRD_PARTY_LICENSES.md and each text of licenses/

The texts are the sections of THIRD_PARTY_NOTICES.md that SECTIONS names, LICENSE, and Joy's license.
Run from the repo root."""
import os
import re
import sys

ZIG = ["Joy", "roc-websocket", "Roc (", "Zig standard library", "musl", "LLVM compiler-rt"]
SECTIONS = {
    "web": ZIG + ["roc-cloudflare-workers"],
    "macos": ZIG,
    "ios": ZIG,
    "android": ZIG,
    "blitz": ZIG + ["Public Suffix List"],
    "dvui": ZIG + ["Public Suffix List"],
}
# A checkout has no list of the crates and libraries of these hosts.
LISTED = ["blitz", "dvui"]
# Folders of a stage's licenses/ with no license text of a program: the NDK links nothing into a desktop
# program, and the patches are source code.
LEFT_OUT = ["android-ndk", "blitz-patches"]
COMMITTED = [p for p in SECTIONS if p not in LISTED]
# Texts of a platform's own, with their headings.
OWN = {
    "macos": [("roc-native-macos (UPL 1.0)", "platforms/macos/LICENSE-UPL")],
    "ios": [("roc-native-macos (UPL 1.0)", "platforms/ios/LICENSE-UPL")],
}
# The sections of platforms/android/THIRD_PARTY_LICENSES.md about code in the APK.
ANDROID = "AndroidX, Jetpack Compose and Material3"
HEAD = """# Licenses of Boink in this app

This app was made with Boink. It has code of Boink and of the projects below, and their licenses want
these texts to go with each copy of the app. The other files of this folder are the licenses of
libraries that only some apps have.
"""
PATHS = """## The code inside a program

The paths `licenses/...` below are those of the release of the platform, at
https://github.com/Karakatiza666/roc-boink/releases. The license texts of these paths are at the end of this
file. The patches of `licenses/blitz-patches/` are in that release, and not in this file.
"""


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def section(title, text):
    return f"## {title}\n\n```\n{text.strip()}\n```\n"


def sections_of(path, titles):
    parts = [p for p in re.split(r"(?m)^(?=## )", read(path)) if p.startswith("## ")]
    out = []
    for title in titles:
        found = [p for p in parts if p.startswith("## " + title)]
        if len(found) != 1:
            sys.exit(f"app-notices: {path} has {len(found)} sections that start with {title!r}")
        out.append(found[0].strip() + "\n")
    return out


def notices(platform):
    parts = [HEAD, section("Boink (UPL 1.0)", read("LICENSE"))]
    parts += sections_of("THIRD_PARTY_NOTICES.md", SECTIONS[platform])
    if platform == "android":
        parts += sections_of("platforms/android/THIRD_PARTY_LICENSES.md", [ANDROID])
    parts += [section(title, read(path)) for title, path in OWN.get(platform, [])]
    parts.append(section("The license of Joy: `licenses/joy/LICENSE`", read("licenses/joy/LICENSE")))
    if platform in LISTED:
        parts.append(section("The Mozilla Public License 2.0, of the Public Suffix List", read("hostlib/psl/LICENSE-MPL-2.0")))
    return "\n".join(parts)


def staged(platform, stage):
    text = notices(platform)
    if platform not in LISTED:
        return text
    texts = os.path.join(stage, "licenses")
    parts = [text, PATHS, read(os.path.join(stage, "THIRD_PARTY_LICENSES.md")).strip() + "\n"]
    for folder, _, files in sorted(os.walk(texts)):
        if os.path.relpath(folder, texts).split(os.sep)[0] in LEFT_OUT:
            continue
        for name in sorted(files):
            path = os.path.join(folder, name)
            shown = "licenses/" + os.path.relpath(path, texts)
            if name != "README.md" and shown != "licenses/joy/LICENSE":
                parts.append(section(f"`{shown}`", read(path)))
    return "\n".join(parts)


def main(args):
    if args in (["--write"], ["--check"]):
        bad = 0
        for platform in COMMITTED:
            path = f"platforms/{platform}/NOTICES.md"
            text = notices(platform)
            if args == ["--write"]:
                open(path, "w", encoding="utf-8").write(text)
            elif not os.path.isfile(path) or read(path) != text:
                print(f"app-notices: {path} is not what scripts/app-notices.py --write makes", file=sys.stderr)
                bad = 1
        return bad
    if len(args) == 3 and args[0] == "--stage" and args[1] in SECTIONS:
        open(os.path.join(args[2], "NOTICES.md"), "w", encoding="utf-8").write(staged(args[1], args[2]))
        return 0
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
