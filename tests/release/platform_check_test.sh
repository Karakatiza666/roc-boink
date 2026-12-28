#!/usr/bin/env bash
# check_platform of scripts/release-lib.sh on a small release that scripts/release-plugin.sh
# makes: the plugin API package (packages/plugin) as roc-boink-plugin-api and the plugin
# platform (platforms/plugin) as roc-boink-plugin, with their urls.txt and manifest.json rows.
# check_platform fetches the two bundles from a local server into an empty home and builds a
# copy of examples/plugin whose Build.roc names both release URLs (roc build of Build.roc:
# the plugin runner). The bundle holds the inputs of each target of roc_target.zig, roc links
# the runner of each from it, and a bundle without one of them fails the check. Then `boink check` of the copy's app.roc builds its runner from the URL
# platform. Last, fetch_all fetches only the kinds platform and package (it skips tool, editor,
# app and an unknown kind) and fails on a manifest without a kind.
# Needs platforms/plugin/targets/ and boink (tools/zig/zig build plugin-host boink; BOINK
# names another boink).
# Run from the repo root: bash tests/release/platform_check_test.sh
. scripts/roc-env.sh
set -euo pipefail
shopt -s inherit_errexit
root=$(pwd)
roc=${ROC:-tools/roc/roc}
roc=$(cd "$(dirname "$roc")" && pwd)/$(basename "$roc")
boink=$(realpath "${BOINK:-zig-out/bin/boink}")
export TMPDIR=${TMPDIR:-$root/.tmp/tmp}
mkdir -p "$TMPDIR" .tmp/release
. scripts/release-lib.sh

die() { echo "[platform-check-test] FAIL: $*" >&2; exit 1; }
[ -x "$boink" ] || die "$boink is missing: run tools/zig/zig build boink"

stage=$(mktemp -d "$root/.tmp/release/platform-test.XXXXXX")
serve_pid=
trap '[ -z "$serve_pid" ] || kill "$serve_pid" 2>/dev/null || true; rm -rf "$stage"' EXIT
trap 'exit 143' TERM
new="$stage/out"
base=https://example.invalid/platform-test
bash scripts/release-plugin.sh 0.0.0 "$base" "$new" || die "release-plugin.sh failed"
pf_url=$(url_of roc-boink-plugin "$new") || die "urls.txt has no roc-boink-plugin"
api_url=$(url_of roc-boink-plugin-api "$new") || die "urls.txt has no roc-boink-plugin-api"
python3 -I - "$new/manifest.json" <<'PY2' || die "the manifest rows of the plugin bundles are wrong"
import json, sys
kinds = {f["name"]: f.get("kind") for f in json.load(open(sys.argv[1]))["files"]}
want = {"roc-boink-plugin-api": "package", "roc-boink-plugin": "platform"}
if kinds != want:
    sys.exit(f"manifest.json kinds {kinds}, not {want}")
PY2

# The copy is deeper than examples/plugin (plugin_copy makes app.roc's paths right).
app="$stage/app"
plugin_copy "$app" "$pf_url" "$api_url" || die "plugin_copy failed"
check_platform "$stage/check-home" "$stage/check" "$new" roc-boink-plugin "$app/Build.roc" \
  || die "check_platform of roc-boink-plugin failed"
[ -x "$app/Build" ] || die "roc build made no runner $app/Build"
plugin_cross_check "$stage/check-home" "$app" || die "plugin_cross_check failed"
pf="$new/${pf_url##*/}"
plugin_bundle_check "$pf" || die "plugin_bundle_check failed on the bundle"
# Mutants: the same bundle without one input of one target.
for lost in targets/arm64mac/libhost.a targets/x64win/kernel32.lib; do
  rm -rf "$stage/mutant"
  mkdir -p "$stage/mutant"
  tar --zstd -xf "$pf" -C "$stage/mutant"
  rm "$stage/mutant/$lost"
  (cd "$stage/mutant" && tar --zstd -cf ../mutant.tar.zst *)
  if log=$(plugin_bundle_check "$stage/mutant.tar.zst" 2>&1); then die "mutant: plugin_bundle_check passed without $lost"; fi
  grep -qF "has no $lost" <<<"$log" || { printf '%s\n' "$log" >&2; die "mutant: wrong message without $lost"; }
done
echo "[platform-check-test] ok: the bundle holds every host, roc links each runner, and a bundle without one fails"
# export_bundle_check (scripts/release.sh, of roc-boink-web): the export platform and the names
# of its inputs, then the same without one of them.
web="$stage/web"
mkdir -p "$web/export"
cp platforms/web/export.roc "$web/export/main.roc"
while read -r t inputs; do
  mkdir -p "$web/export/targets/$t"
  for f in $inputs; do echo x >"$web/export/targets/$t/$f"; done
done <<<"$(plugin_targets)"
(cd "$web" && tar --zstd -cf ../web.tar.zst *)
export_bundle_check "$stage/web.tar.zst" || die "export_bundle_check failed on a whole bundle"
for lost in export/targets/x64mac/libhost.a export/targets/x64win/kernel32.lib; do
  mv "$web/$lost" "$stage/lost"
  (cd "$web" && tar --zstd -cf ../web.tar.zst *)
  if log=$(export_bundle_check "$stage/web.tar.zst" 2>&1); then die "mutant: export_bundle_check passed without $lost"; fi
  grep -qF "has no $lost" <<<"$log" || { printf '%s\n' "$log" >&2; die "mutant: wrong message without $lost"; }
  mv "$stage/lost" "$web/$lost"
done
echo "[platform-check-test] ok: export_bundle_check fails on a web bundle without one export input"
echo "[platform-check-test] ok: check_platform builds the plugin runner of a plugin copy on the release URLs"

# boink builds its own runner from the URL platform (in the Roc cache of check-home) and runs
# the plugin on Page.up.
if ! log=$(cd "$app" && HOME="$stage/check-home" XDG_CACHE_HOME="$stage/check-home/.cache" "$boink" check --roc="$roc" app.roc 2>&1); then
  printf '%s\n' "$log" >&2
  die "boink check of the plugin copy failed"
fi
ls "$app"/.boink/*/runner/* >/dev/null 2>&1 || { printf '%s\n' "$log" >&2; die "boink check made no runner"; }
echo "[platform-check-test] ok: boink check of the copy builds its runner from the URL platform"

python3 -I - "$new/manifest.json" <<'PY2'
import json, sys
m = json.load(open(sys.argv[1]))
for f in m["files"]:
    if f["name"] == "roc-boink-plugin":
        del f["kind"]
json.dump(m, open(sys.argv[1], "w"), indent=2)
PY2
if log=$(check_platform "$stage/check-home" "$stage/check" "$new" roc-boink-plugin "$app/Build.roc" 2>&1); then
  die "check_platform passed on a manifest without the kind of roc-boink-plugin"
fi
grep -q 'no kind (platform or package) for roc-boink-plugin' <<<"$log" || { printf '%s\n' "$log" >&2; die "no kind message"; }
echo "[platform-check-test] ok: fetch_all fails on a bundle without a kind"

# fetch_all fetches only the kinds platform and package (an allow-list). A row of kind tool
# (scripts/release-tools.sh), editor (scripts/release-vscode.sh, the VSIX), app
# (scripts/release-boink-tool.sh) or an unknown kind is
# skipped: no fetch (no server runs now, so a fetch would fail). Its mutant: the same row as a
# package is fetched, and fails.
for kind in tool editor app no-such-kind; do
  tool="$stage/$kind"
  mkdir -p "$tool"
  echo "boink-x86_64-linux https://example.invalid/boink-0.0.0-x86_64-linux.tar.gz" >"$tool/urls.txt"
  printf '{"files": [{"name": "boink-x86_64-linux", "kind": "%s", "file": "boink-0.0.0-x86_64-linux.tar.gz"}]}\n' "$kind" >"$tool/manifest.json"
  serve_port=1
  fetch_all "$stage/tool-home" "$tool" "$tool" || die "fetch_all did not skip a row of kind $kind"
  sed -i "s/\"$kind\"/\"package\"/" "$tool/manifest.json"
  if timeout 60 bash -c '. scripts/release-lib.sh; roc=$1; fetch_all "$2/tool-home" "$3" "$3"' _ "$roc" "$stage" "$tool" >/dev/null 2>&1; then
    die "mutant: fetch_all passed on the $kind row as a package (it must fetch it, and the fetch fails)"
  fi
  echo "[platform-check-test] ok: fetch_all skips a row of kind $kind (its mutant as a package is fetched and fails)"
done
