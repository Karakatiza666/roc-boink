#!/usr/bin/env bash
# The macOS half of a release against the Linux half:
#   scripts/release-check-macos.sh MANIFEST_JSON MANIFEST_MACOS_JSON [RELEASE_DIR]
# manifest.json is scripts/release.sh's; manifest-macos.json is scripts/release-macos.sh's (the
# Mac job's artifact `release-macos`). The Mac job bundles roc-boink-core and roc-boink-appkit
# itself, so the platform bundle roc-boink-macos names core by a URL that is a content hash.
# They pass when both halves are of one clean commit, one version, one roc and one base URL, and
# both package bundles have the same file, hash, sha256 and bytes in the two manifests: then the
# platform's URLs are the release's.
# With a third argument, the release directory with the Mac bundles and manifest-macos.json
# copied in, every file of manifest-macos.json must be there with its sha256 and bytes; then
# the platform bundle and manifest-macos.json join its SHA256SUMS.
set -euo pipefail
[ $# -ge 2 ] && [ $# -le 3 ] || { sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' >&2; exit 2; }
exec python3 -I - "$@" << 'PY'
import hashlib, json, os, sys
lin, mac = (json.load(open(p)) for p in sys.argv[1:3])
bad = []
for key in ("version", "commit", "roc", "base_url"):
    if lin.get(key) != mac.get(key):
        bad.append(f"{key}: manifest.json has {lin.get(key)!r}, manifest-macos.json {mac.get(key)!r}")
if str(lin.get("commit", "")).endswith("-dirty") or lin.get("commit") == "unknown":
    bad.append(f"commit {lin.get('commit')!r} is not a clean commit")
by_name = lambda m: {f["name"]: f for f in m["files"]}
l, m = by_name(lin), by_name(mac)
for name in ("roc-boink-core", "roc-boink-appkit"):
    if name not in l or name not in m:
        bad.append(f"{name} is missing from " + ("manifest.json" if name not in l else "manifest-macos.json"))
        continue
    for key in ("file", "hash", "url", "sha256", "bytes"):
        if l[name].get(key) != m[name].get(key):
            bad.append(f"{name} {key}: manifest.json has {l[name].get(key)!r}, manifest-macos.json {m[name].get(key)!r}")
if [f.get("kind") for f in mac["files"] if f["name"] == "roc-boink-macos"] != ["platform"]:
    bad.append("manifest-macos.json has no row roc-boink-macos of kind platform")
if len(sys.argv) > 3:
    for f in mac["files"]:
        path = os.path.join(sys.argv[3], f["file"])
        if not os.path.exists(path):
            bad.append(f"{path} is missing")
            continue
        data = open(path, "rb").read()
        if hashlib.sha256(data).hexdigest() != f["sha256"] or len(data) != f["bytes"]:
            bad.append(f"{path}: its sha256 or bytes differ from manifest-macos.json")
for b in bad:
    print("release-check-macos:", b, file=sys.stderr)
if bad:
    sys.exit(1)
if len(sys.argv) > 3:
    sums = os.path.join(sys.argv[3], "SHA256SUMS")
    old = [line for line in open(sums) if line.strip()]
    names = [f["file"] for f in mac["files"]] + ["manifest-macos.json"]
    keep = [line for line in old if line.split(None, 1)[1].strip() not in names]
    new = [hashlib.sha256(open(os.path.join(sys.argv[3], n), "rb").read()).hexdigest() + "  " + n + "\n" for n in names]
    with open(sums, "w") as f:
        f.writelines(sorted(keep + new, key=lambda line: line.split(None, 1)[1]))
print(f"release-check-macos: pass: {lin['version']} at {lin['commit']}, roc-boink-core and roc-boink-appkit equal in both halves, the platform roc-boink-macos")
PY
