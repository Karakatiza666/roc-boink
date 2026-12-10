#!/usr/bin/env bash
# The VS Code extension of a release (editors/vscode) as one VSIX:
#
# | File                         | What                                                       |
# |------------------------------|------------------------------------------------------------|
# | boink-vscode-VERSION.vsix    | the extension, its version VERSION (the Boink release's)   |
#
# The VSIX is made from a copy of editors/vscode (no node_modules, dist, .tmp or *.vsix; the
# extension's node_modules linked in, so `npm ci` in editors/vscode comes first): the copy's
# package.json gets the version VERSION, so the extension and the release cannot drift, and the
# repository's LICENSE and THIRD_PARTY_NOTICES.md with only the sections of the npm packages
# that dist/extension.js bundles (notices --only, scripts/release-lib.sh). `vsce package --no-dependencies` builds it (its prepublish bundles
# dist/extension.js with esbuild). The zip is then made deterministic (vsce's entry order
# varies): [Content_Types].xml, extension.vsixmanifest, then the rest by name, each with the time 1980-01-01 00:00, mode 0644, deflate; it is made twice and
# compared with cmp. With the default boink.version (empty), the extension runs the boink of
# its own version, the archive of the same release (scripts/release-tools.sh).
#
# The rows: manifest.json has one row of kind "editor" (name boink-vscode, file, url, sha256,
# bytes; old editor rows of that name are replaced), and SHA256SUMS a line. urls.txt has no
# row: Roc never fetches an editor extension.
#
#   scripts/release-vscode.sh VERSION OUT_DIR [BASE_URL]
#       the VSIX into OUT_DIR, its row into OUT_DIR/manifest.json (made when it is not there),
#       SHA256SUMS made again, then `check`. BASE_URL: the manifest's base_url, else the GitHub
#       release URL of VERSION.
#   scripts/release-vscode.sh check OUT_DIR
#       the row's sha256, bytes and url; the VSIX's file list: extension/package.json with the
#       version of the manifest, dist/extension.js, both syntaxes, language-configuration.json
#       the licence (vsce stores LICENSE as extension/LICENSE.txt) and THIRD_PARTY_NOTICES.md with
#       the sections of the bundled npm packages; nothing from src/, test/
#       or node_modules/.
#
# As a function: source this file, then `release_vscode VERSION OUT [BASE]` and
# `vscode_check OUT` (and `vscode_steps`, the npm ci that comes first). They use the caller's
# `die`. Run from a capped job (scripts/job.sh medium: 126 MiB).

VSCODE_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
VSCODE_EXT=$VSCODE_ROOT/editors/vscode
VSCODE_WORK=$VSCODE_ROOT/.tmp/release-vscode

# vscode_steps: the build of the extension's tools (scripts/release-platforms.sh steps/build).
vscode_steps() { echo "npm --prefix editors/vscode ci --no-audit --no-fund"; }

# vscode_vsix VERSION FILE: the VSIX of VERSION as FILE (deterministic).
vscode_vsix() {
  local version=$1 file=$2 st=$VSCODE_WORK/stage
  [ -d "$VSCODE_EXT/node_modules/@vscode/vsce" ] || die "no $VSCODE_EXT/node_modules: run npm ci in editors/vscode"
  rm -rf "$st"
  mkdir -p "$st"
  (cd "$VSCODE_EXT" && find . -mindepth 1 -maxdepth 1 ! -name node_modules ! -name dist ! -name .tmp ! -name '*.vsix' ! -name LICENSE \
    -exec cp -r {} "$st/" \;)
  ln -s "$VSCODE_EXT/node_modules" "$st/node_modules"
  cp "$VSCODE_ROOT/LICENSE" "$st/LICENSE"
  # The notices of the npm packages that esbuild bundles into dist/extension.js.
  (cd "$VSCODE_ROOT" && notices "$st" --only "vscode-languageclient" "minimatch, semver") || die "the notices of the VSIX"
  node -e '
const fs = require("fs"), p = process.argv[1] + "/package.json", d = JSON.parse(fs.readFileSync(p, "utf8"));
d.version = process.argv[2];
fs.writeFileSync(p, JSON.stringify(d, null, 2) + "\n");' "$st" "$version" || die "the version of the VSIX's package.json"
  (cd "$st" && node_modules/.bin/vsce package --no-dependencies -o "$st/raw.vsix" >&2) || die "vsce package failed"
  python3 -I - "$st/raw.vsix" "$file" <<'PY' || die "the VSIX was not made deterministic"
import sys, zipfile
src, dst = sys.argv[1:]
with zipfile.ZipFile(src) as zi, zipfile.ZipFile(dst, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as zo:
    first = {"[Content_Types].xml": 0, "extension.vsixmanifest": 1}
    for info in sorted(zi.infolist(), key=lambda i: (first.get(i.filename, 2), i.filename)):
        if info.is_dir():
            continue
        z = zipfile.ZipInfo(info.filename, (1980, 1, 1, 0, 0, 0))
        z.compress_type = zipfile.ZIP_DEFLATED
        z.external_attr = 0o100644 << 16
        z.create_system = 3
        zo.writestr(z, zi.read(info), compresslevel=9)
PY
  rm -rf "$st"
}

# release_vscode VERSION OUT [BASE]: the VSIX into OUT, made twice and compared, and its row in
# OUT/manifest.json (kind "editor"; no urls.txt row).
release_vscode() {
  local version=$1 out=$2 base=${3:-} f
  mkdir -p "$out" "$VSCODE_WORK"
  if [ -z "$base" ] && [ -f "$out/manifest.json" ]; then
    base=$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["base_url"])' "$out/manifest.json")
  fi
  base=${base:-https://github.com/Karakatiza666/roc-boink/releases/download/$version}
  base=${base%/}
  f=boink-vscode-$version.vsix
  vscode_vsix "$version" "$out/$f"
  vscode_vsix "$version" "$VSCODE_WORK/$f.again"
  cmp "$out/$f" "$VSCODE_WORK/$f.again" || die "$f is not the same when made twice"
  rm -f "$VSCODE_WORK/$f.again"
  python3 -I - "$out" "$version" "$base" "$f" <<'PY' || die "the editor row was not written"
import hashlib, json, os, sys
out, version, base, file = sys.argv[1:]
path = os.path.join(out, "manifest.json")
man = json.load(open(path)) if os.path.exists(path) else {"version": version, "base_url": base, "files": []}
man["files"] = [r for r in man["files"] if not (r.get("kind") == "editor" and r.get("name") == "boink-vscode")]
data = open(os.path.join(out, file), "rb").read()
man["files"].append({"name": "boink-vscode", "kind": "editor", "file": file, "url": f"{base}/{file}",
                     "sha256": hashlib.sha256(data).hexdigest(), "bytes": len(data)})
with open(path, "w") as f:
    json.dump(man, f, indent=2)
    f.write("\n")
PY
  echo "[release-vscode] $f: $(stat -c %s "$out/$f") B" >&2
}

# vscode_check OUT: the checks of the VSIX that OUT/manifest.json names (see the top).
vscode_check() {
  local out=$1
  if [ -f "$out/urls.txt" ] && grep -q 'boink-vscode' "$out/urls.txt"; then
    echo "[release-vscode] FAIL: urls.txt has an editor row (Roc never fetches an editor extension)" >&2
    return 1
  fi
  python3 -I - "$out" <<'PY'
import hashlib, json, os, sys, zipfile
out = sys.argv[1]
man = json.load(open(os.path.join(out, "manifest.json")))
rows = [r for r in man["files"] if r.get("kind") == "editor" and r.get("name") == "boink-vscode"]
if len(rows) != 1:
    sys.exit(f"[release-vscode] FAIL: manifest.json has {len(rows)} boink-vscode rows, not one")
r, version = rows[0], man["version"]
want = f"boink-vscode-{version}.vsix"
if r["file"] != want:
    sys.exit(f"[release-vscode] FAIL: the row names {r['file']}, not {want}")
data = open(os.path.join(out, r["file"]), "rb").read()
if hashlib.sha256(data).hexdigest() != r["sha256"] or len(data) != r["bytes"] or r["url"].rsplit("/", 1)[1] != r["file"]:
    sys.exit(f"[release-vscode] FAIL: {r['file']} is not the manifest's (sha256, bytes or url)")
fails = []
with zipfile.ZipFile(os.path.join(out, r["file"])) as z:
    names = set(z.namelist())
    for n in ["extension.vsixmanifest", "extension/package.json", "extension/dist/extension.js",
              "extension/syntaxes/boink.tmLanguage.json", "extension/syntaxes/roc.tmLanguage.json",
              "extension/language-configuration.json", "extension/LICENSE.txt", "extension/THIRD_PARTY_NOTICES.md"]:
        if n not in names:
            fails.append(f"no {n}")
    for n in sorted(names):
        if n.startswith(("extension/src/", "extension/test/", "extension/node_modules/", "extension/scripts/")) or n.endswith(".ts"):
            fails.append(f"holds {n}")
    if "extension/package.json" in names:
        pkg = json.loads(z.read("extension/package.json"))
        if "extension/THIRD_PARTY_NOTICES.md" in names:
            tpn = z.read("extension/THIRD_PARTY_NOTICES.md").decode()
            for h in ["## vscode-languageclient", "## minimatch, semver"]:
                if h not in tpn:
                    fails.append(f"THIRD_PARTY_NOTICES.md has no section {h[3:]}")
        if pkg.get("version") != version:
            fails.append(f"extension/package.json has the version {pkg.get('version')}, not {version}")
        scopes = {g.get("scopeName") for g in pkg.get("contributes", {}).get("grammars", [])}
        if scopes != {"text.html.boink", "source.roc.boink"}:
            fails.append(f"the grammars are {sorted(map(str, scopes))}")
for f in fails:
    print(f"[release-vscode] FAIL: {r['file']}: {f}", file=sys.stderr)
if fails:
    sys.exit(1)
print(f"[release-vscode] {r['file']}: {len(data)} B, {len(names)} entries, version {version}", file=sys.stderr)
PY
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  set -euo pipefail
  shopt -s inherit_errexit
  cd "$VSCODE_ROOT"
  export TMPDIR=${TMPDIR:-$VSCODE_ROOT/.tmp/tmp}
  mkdir -p "$TMPDIR"
  . scripts/release-lib.sh
  die() { echo "release-vscode.sh: $*" >&2; exit 1; }
  case ${1:-} in
  check) [ $# -eq 2 ] || die "check OUT_DIR"; vscode_check "$(cd "$2" && pwd)" || die "the check of the VSIX failed" ;;
  [0-9]*)
    [[ $1 =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "the version $1 is not MAJOR.MINOR.PATCH"
    [ $# -ge 2 ] || die "VERSION OUT_DIR [BASE_URL]"
    mkdir -p "$2"
    out=$(cd "$2" && pwd)
    release_vscode "$1" "$out" "${3:-}"
    (cd "$out" && find . -type f ! -name SHA256SUMS -printf '%P\n' | LC_ALL=C sort | xargs -d '\n' sha256sum > SHA256SUMS)
    vscode_check "$out" || die "the check of the VSIX failed"
    echo "[release-vscode] the VSIX of $1 in $out: passed" >&2
    ;;
  *) sed -n '2,/^VSCODE_ROOT=/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 2 ;;
  esac
fi
