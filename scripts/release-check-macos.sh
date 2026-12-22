#!/usr/bin/env bash
# A half of a release that the Mac makes (macOS or iOS) against the Linux half:
#   scripts/release-check-macos.sh MANIFEST_JSON MANIFEST_MACOS_JSON|MANIFEST_IOS_JSON [RELEASE_DIR]
# manifest.json is scripts/release.sh's; manifest-macos.json is scripts/release-macos.sh's (the
# Mac job's artifact `release-macos`). The Mac job bundles roc-boink-core and roc-boink-appkit
# itself, so the platform bundle roc-boink-macos names core by a URL that is a content hash.
# They pass when both halves are of one clean commit, one version, one roc and one base URL, and
# both package bundles have the same file, hash, sha256 and bytes in the two manifests: then the
# platform's URLs are the release's.
# With a third argument, the release directory with the Mac bundles and manifest-macos.json
# copied in, every file of manifest-macos.json must be there with its sha256 and bytes; then
# the platform bundle and manifest-macos.json join its SHA256SUMS.
# manifest-ios.json (scripts/release-ios.sh, the Mac job's artifact `release-ios`) is checked the
# same way: its packages are roc-boink-core and roc-boink-mobile, its platform roc-boink-ios, and
# header-ios.roc joins SHA256SUMS with them.
# For the macOS manifest, the directory of MANIFEST_MACOS_JSON must also hold dvui-arm64mac/ (the
# DVUI host targets of the same run, built from the same commit; scripts/release-dvui.sh).
set -euo pipefail
[ $# -ge 2 ] && [ $# -le 3 ] || { sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' >&2; exit 2; }
exec python3 -I - "$@" << 'PY'
import hashlib, json, os, sys
lin, mac = (json.load(open(p)) for p in sys.argv[1:3])
bad = []
for key in ("version", "commit", "roc", "base_url"):
    if lin.get(key) != mac.get(key):
        bad.append(f"{key}: manifest.json has {lin.get(key)!r}, {other} {mac.get(key)!r}")
if str(lin.get("commit", "")).endswith("-dirty") or lin.get("commit") == "unknown":
    bad.append(f"commit {lin.get('commit')!r} is not a clean commit")
by_name = lambda m: {f["name"]: f for f in m["files"]}
other = os.path.basename(sys.argv[2])
ios = any(f["name"] == "roc-boink-ios" for f in mac["files"])
platform, packages, header = ("roc-boink-ios", ("roc-boink-core", "roc-boink-mobile"), ["header-ios.roc"]) if ios else ("roc-boink-macos", ("roc-boink-core", "roc-boink-appkit"), [])
l, m = by_name(lin), by_name(mac)
for name in packages:
    if name not in l or name not in m:
        bad.append(f"{name} is missing from " + ("manifest.json" if name not in l else other))
        continue
    for key in ("file", "hash", "url", "sha256", "bytes"):
        if l[name].get(key) != m[name].get(key):
            bad.append(f"{name} {key}: manifest.json has {l[name].get(key)!r}, {other} {m[name].get(key)!r}")
if [f.get("kind") for f in mac["files"] if f["name"] == platform] != ["platform"]:
    bad.append(f"{other} has no row {platform} of kind platform")
if not ios:
    dvui = os.path.join(os.path.dirname(sys.argv[2]), "dvui-arm64mac")
    for n in ("window.inputs", "headless.inputs", "build.txt"):
        if not os.path.isfile(os.path.join(dvui, n)):
            bad.append(f"{os.path.join(dvui, n)} is missing (the Mac artifact's DVUI targets)")
    if os.path.isfile(os.path.join(dvui, "build.txt")):
        got = dict(line.split(" ", 1) for line in open(os.path.join(dvui, "build.txt")).read().splitlines()).get("commit")
        if got != mac.get("commit"):
            bad.append(f"{dvui} was built from commit {got}, {other} is of {mac.get('commit')}")
if len(sys.argv) > 3:
    for f in mac["files"]:
        path = os.path.join(sys.argv[3], f["file"])
        if not os.path.exists(path):
            bad.append(f"{path} is missing")
            continue
        data = open(path, "rb").read()
        if hashlib.sha256(data).hexdigest() != f["sha256"] or len(data) != f["bytes"]:
            bad.append(f"{path}: its sha256 or bytes differ from {other}")
    bad += [f"{os.path.join(sys.argv[3], n)} is missing" for n in header + [other] if not os.path.exists(os.path.join(sys.argv[3], n))]
for b in bad:
    print("release-check-macos:", b, file=sys.stderr)
if bad:
    sys.exit(1)
if len(sys.argv) > 3:
    sums = os.path.join(sys.argv[3], "SHA256SUMS")
    old = [line for line in open(sums) if line.strip()]
    names = [f["file"] for f in mac["files"]] + [other] + header
    keep = [line for line in old if line.split(None, 1)[1].strip() not in names]
    new = [hashlib.sha256(open(os.path.join(sys.argv[3], n), "rb").read()).hexdigest() + "  " + n + "\n" for n in names]
    with open(sums, "w") as f:
        f.writelines(sorted(keep + new, key=lambda line: line.split(None, 1)[1]))
print(f"release-check-macos: pass: {lin['version']} at {lin['commit']}, {packages[0]} and {packages[1]} equal in both halves, the platform {platform}")
PY
