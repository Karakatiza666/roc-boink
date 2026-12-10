#!/usr/bin/env bash
# The boink tool bundles (TL1, scripts/release-boink-tool.sh): build them for every target of
# platforms/boink-tool/main.roc at the version of build.zig.zon, and check them
# (boink_tool_check: the bundle contents, then `tln tool install` through the fake GitHub
# API and `boink --version`). Then each mutant of the release directory must fail the check:
#
# | Mutant          | The release directory                                     | Fails at      |
# |-----------------|-----------------------------------------------------------|---------------|
# | wrong prefix    | the app bundle is boinkx-<hash>.tar.zst                    | row 1         |
# | two app bundles | a second boink-<hash>.tar.zst (another app, its own hash) | row 1         |
# | no roc: pin     | the app bundle made again without its `roc:` line          | row 3         |
# | no notice       | the platform bundle without licenses/boink/mingw-w64-COPYING (a plain tar) | row 2 |
# | missing target  | the platform bundle without one libhost.a (a plain tar)   | row 2         |
#
# Needs platforms/boink-tool/targets/<target>/libhost.a (tools/zig/zig build boink-tool-host)
# and tln (TLN names another). Run from the repo root: bash tests/release/boink_tool_test.sh
set -euo pipefail
shopt -s inherit_errexit
cd "$(dirname "$0")/../.."
root=$(pwd)
. scripts/roc-env.sh
export TMPDIR=${TMPDIR:-$root/.tmp/tmp}
mkdir -p "$TMPDIR" .tmp/release
roc=$root/tools/roc/roc
. scripts/release-lib.sh
. scripts/release-boink-tool.sh
die() { echo "boink_tool_test: $*" >&2; exit 1; }
version=$(sed -n 's/^    \.version = "\([^"]*\)",$/\1/p' build.zig.zon)
[ -n "$version" ] || die "build.zig.zon has no .version"
w=$root/.tmp/boink-tool-test
rm -rf "$w"
mkdir -p "$w"
stage=$w/stage new=$w/dist home=$w/home serve_pid=
trap '[ -z "$serve_pid" ] || kill "$serve_pid" 2>/dev/null || true' EXIT
mkdir -p "$stage" "$new"
new_home "$home"
serve_dir "$new" "$stage"
read -r pf app < <(release_boink_tool "$version" "https://github.com/Karakatiza666/roc-boink/releases/download/$version")
# The rows: roc-boink-tool is a platform (in urls.txt), boink an app (not in urls.txt), and
# fetch_all (the allow-list of release-lib.sh) fetches the platform and skips the app.
python3 -I - "$new" "$pf" "$app" <<'PY' || die "the manifest rows of the bundles"
import json, os, sys
d, pf, app = sys.argv[1:]
rows = {f["name"]: (f["kind"], f["file"]) for f in json.load(open(os.path.join(d, "manifest.json")))["files"]}
want = {"roc-boink-tool": ("platform", pf), "boink": ("app", app)}
if rows != want:
    sys.exit(f"manifest.json rows {rows}, not {want}")
urls = [l.split()[0] for l in open(os.path.join(d, "urls.txt")).read().splitlines()]
if urls != ["roc-boink-tool"]:
    sys.exit(f"urls.txt names {urls}, not only roc-boink-tool")
PY
RELEASE_NO_SEED=1 new_home "$w/fetch-home"
fetch_all "$w/fetch-home" "$stage" "$new" || die "fetch_all of the release directory"
h=${pf#roc-boink-tool-}
[ -d "$w/fetch-home/.cache/roc/packages/${h%.tar.zst}" ] || die "fetch_all did not fetch $pf"
h=${app#boink-}
[ ! -e "$w/fetch-home/.cache/roc/packages/${h%.tar.zst}" ] || die "fetch_all fetched the app $app"
echo "[boink-tool-test] ok: manifest.json has roc-boink-tool (platform) and boink (app); fetch_all fetches the platform and skips the app"
kill "$serve_pid"; wait "$serve_pid" 2>/dev/null || true; serve_pid=
boink_tool_check "$new" "$version" "$w/check"
echo "[boink-tool-test] ok: the bundles install with Talon, and boink --version is boink $version"

# mutant NAME: the check of $w/m/NAME must fail; its message goes to $w/m/NAME.log.
mutant() {
  if (die() { echo "$*" >&2; exit 1; }; boink_tool_check "$w/m/$1" "$version" "$w/m/$1.work") >"$w/m/$1.log" 2>&1; then
    cat "$w/m/$1.log" >&2
    die "mutant $1: the check passed"
  fi
  echo "[boink-tool-test] ok: mutant $1 fails: $(grep -m1 'check:' "$w/m/$1.log" || tail -1 "$w/m/$1.log")"
}
# copy NAME: a copy of the release directory for a mutant.
copy() { rm -rf "$w/m/$1"; mkdir -p "$w/m"; cp -r "$new" "$w/m/$1"; }
# rebundle DIR NAME: bundle the extracted directory DIR as NAME-<hash>.tar.zst in $w/m/.out.
rebundle() {
  local files
  rm -rf "$w/m/.out"; mkdir -p "$w/m/.out"
  files=$(cd "$1" && find . -type f ! -path ./main.roc | sed 's#^\./##' | LC_ALL=C sort)
  # shellcheck disable=SC2086
  (cd "$1" && HOME="$home" XDG_CACHE_HOME="$home/.cache" timeout 300 "$roc" bundle --output-dir "$w/m/.out" main.roc $files >/dev/null 2>&1)
  ls "$w/m/.out"/*.tar.zst
}

copy wrong-prefix
mv "$w/m/wrong-prefix/$app" "$w/m/wrong-prefix/boinkx-${app#boink-}"
mutant wrong-prefix

copy two-apps
mkdir -p "$w/m/two"; tar --zstd -xf "$new/$app" -C "$w/m/two"
echo "# another app" >>"$w/m/two/main.roc"
b=$(rebundle "$w/m/two"); cp "$b" "$w/m/two-apps/boink-$(basename "$b")"
mutant two-apps

copy no-pin
mkdir -p "$w/m/nopin"; tar --zstd -xf "$new/$app" -C "$w/m/nopin"
sed -i '/^\troc: "nightly-/d' "$w/m/nopin/main.roc"
! grep -q 'roc:' "$w/m/nopin/main.roc" || die "the no-pin copy still has a roc: line"
b=$(rebundle "$w/m/nopin"); rm "$w/m/no-pin/$app"; cp "$b" "$w/m/no-pin/boink-$(basename "$b")"
mutant no-pin

copy missing-target
mkdir -p "$w/m/notarget"; tar --zstd -xf "$new/$pf" -C "$w/m/notarget"
t=$(ls "$w/m/notarget/targets" | tail -1); rm -r "$w/m/notarget/targets/$t"
# roc bundle refuses a platform whose main.roc names a target with no file ("Expected file at:
# targets/<target>"), so the mutant is a plain tar under the bundle's name.
(cd "$w/m/notarget" && tar --zstd -cf "$w/m/missing-target/$pf" main.roc LICENSE THIRD_PARTY_NOTICES.md targets)
mutant missing-target
copy no-notice
mkdir -p "$w/m/nonotice"; tar --zstd -xf "$new/$pf" -C "$w/m/nonotice"
rm "$w/m/nonotice/licenses/boink/mingw-w64-COPYING"
(cd "$w/m/nonotice" && tar --zstd -cf "$w/m/no-notice/$pf" .)
mutant no-notice
echo "[boink-tool-test] ok: every mutant fails the check"
