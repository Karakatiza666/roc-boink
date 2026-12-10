#!/usr/bin/env bash
# scripts/release-vscode.sh (after npm ci in editors/vscode): the VSIX, its row and its check
# pass, then five mutants, each on a copy of the release directory, must fail the check:
#   1. the VSIX's extension/package.json with another version;
#   2. the VSIX without extension/dist/extension.js;
#   3. the VSIX with a file of src/ (extension/src/extension.ts);
#   4. manifest.json with another sha256 in the boink-vscode row;
#   5. the VSIX without THIRD_PARTY_NOTICES.md (the notices of the bundled npm packages).
# Each run has a time limit. Run from the repo root in a capped job: bash tests/release/vscode_test.sh
set -euo pipefail
shopt -s inherit_errexit
root=$(pwd)
export TMPDIR=${TMPDIR:-$root/.tmp/tmp}
mkdir -p "$TMPDIR" .tmp/release
die() { echo "[vscode-test] FAIL: $*" >&2; exit 1; }
stage=$(mktemp -d "$root/.tmp/release/vscode-test.XXXXXX")
trap 'rm -rf "$stage"' EXIT
trap 'exit 143' TERM

timeout 300 bash scripts/release-vscode.sh 0.0.0 "$stage/good" https://example.invalid/vscode-test > "$stage/good.log" 2>&1 \
  || { tail -30 "$stage/good.log" >&2; die "release-vscode.sh failed"; }
grep -q ' boink-vscode-0.0.0.vsix$' "$stage/good/SHA256SUMS" || die "SHA256SUMS has no line of the VSIX"
[ ! -f "$stage/good/urls.txt" ] || ! grep -q boink-vscode "$stage/good/urls.txt" || die "urls.txt has an editor row"
echo "[vscode-test] ok: the VSIX, its row and its check"

# mutate N WHAT: a copy of good as mutN, the VSIX rewritten by the python below (WHAT: version,
# no-dist, src) or the manifest's sha256 changed (sha); then check must fail.
mutate() {
  local n=$1 what=$2
  cp -r "$stage/good" "$stage/mut$n"
  python3 -I - "$stage/mut$n" "$what" <<'PY'
import json, os, sys, zipfile
d, what = sys.argv[1:]
man = os.path.join(d, "manifest.json")
m = json.load(open(man))
row = [r for r in m["files"] if r.get("name") == "boink-vscode"][0]
if what == "sha":
    row["sha256"] = "0" * 64
    json.dump(m, open(man, "w"), indent=2)
    sys.exit(0)
p = os.path.join(d, row["file"])
with zipfile.ZipFile(p) as z:
    items = [(i, z.read(i)) for i in z.infolist()]
with zipfile.ZipFile(p, "w", zipfile.ZIP_DEFLATED) as z:
    for i, data in items:
        if what == "no-dist" and i.filename == "extension/dist/extension.js":
            continue
        if what == "no-notices" and i.filename == "extension/THIRD_PARTY_NOTICES.md":
            continue
        if what == "version" and i.filename == "extension/package.json":
            pkg = json.loads(data)
            pkg["version"] = "9.9.9"
            data = json.dumps(pkg).encode()
        z.writestr(i, data)
    if what == "src":
        z.writestr("extension/src/extension.ts", "export {};\n")
# The row follows the new bytes, so only the content check can fail.
import hashlib
data = open(p, "rb").read()
row["sha256"], row["bytes"] = hashlib.sha256(data).hexdigest(), len(data)
json.dump(m, open(man, "w"), indent=2)
PY
  if timeout 120 bash scripts/release-vscode.sh check "$stage/mut$n" > "$stage/mut$n.log" 2>&1; then die "mutant $n ($what) passed the check"; fi
  grep -q "$3" "$stage/mut$n.log" || { tail "$stage/mut$n.log" >&2; die "mutant $n ($what): no message '$3'"; }
  echo "[vscode-test] ok: mutant $n ($what) fails"
}
mutate 1 version "has the version 9.9.9"
mutate 2 no-dist "no extension/dist/extension.js"
mutate 3 src "holds extension/src/extension.ts"
mutate 4 sha "is not the manifest's"
mutate 5 no-notices "no extension/THIRD_PARTY_NOTICES.md"
if [ -n "${VSCODE_TEST_LOGS:-}" ]; then cp "$stage"/*.log "$VSCODE_TEST_LOGS/"; fi
echo "[vscode-test] passed"
