#!/usr/bin/env bash
# check_platform of scripts/release-lib.sh on a small release that this test makes: the plugin
# API package (packages/plugin) as roc-boink-plugin-api and the plugin platform
# (platforms/plugin, x64glibc) as roc-boink-plugin, with urls.txt and a manifest.json that
# gives the kind of each bundle. check_platform fetches the two bundles from a local server
# into an empty home and builds an app on the platform URL. Then it checks that fetch_all
# fails on a manifest without a kind.
# Needs platforms/plugin/targets/x64glibc/libhost.a (tools/zig/zig build plugin-host).
# Run from the repo root: bash tests/release/platform_check_test.sh
. scripts/roc-env.sh
set -euo pipefail
shopt -s inherit_errexit
root=$(pwd)
roc=${ROC:-tools/roc/roc}
roc=$(cd "$(dirname "$roc")" && pwd)/$(basename "$roc")
export TMPDIR=${TMPDIR:-$root/.tmp/tmp}
mkdir -p "$TMPDIR" .tmp/release
. scripts/release-lib.sh

die() { echo "[platform-check-test] FAIL: $*" >&2; exit 1; }
host=platforms/plugin/targets/x64glibc/libhost.a
[ -f "$host" ] || die "$host is missing: run tools/zig/zig build plugin-host"

stage=$(mktemp -d "$root/.tmp/release/platform-test.XXXXXX")
serve_pid=
trap '[ -z "$serve_pid" ] || kill "$serve_pid" 2>/dev/null || true; rm -rf "$stage"' EXIT
trap 'exit 143' TERM
new="$stage/out"
home="$stage/home"
base=https://example.invalid/platform-test
mkdir -p "$new"
new_home "$home"
serve_dir "$new" "$stage"

# The package first: the platform names it by URL, so it goes into the Roc cache of `home`.
mkdir "$stage/roc-boink-plugin-api"
cp packages/plugin/*.roc "$stage/roc-boink-plugin-api/"
notices "$stage/roc-boink-plugin-api"
api_file=$(bundle roc-boink-plugin-api)
fetch "$home" "$stage" "$api_file" package || die "cannot fetch $api_file"

mkdir -p "$stage/roc-boink-plugin/targets/x64glibc"
cp platforms/plugin/main.roc platforms/plugin/Host.roc "$stage/roc-boink-plugin/"
cp "$host" "$stage/roc-boink-plugin/targets/x64glibc/"
replace "$stage/roc-boink-plugin/main.roc" 'plugin: "../../packages/plugin/main.roc"' "plugin: \"$base/$api_file\""
notices "$stage/roc-boink-plugin"
pf_file=$(bundle roc-boink-plugin)
kill "$serve_pid" 2>/dev/null || true
wait "$serve_pid" 2>/dev/null || true
serve_pid=

printf 'roc-boink-plugin-api %s\nroc-boink-plugin %s\n' "$base/$api_file" "$base/$pf_file" >"$new/urls.txt"
manifest() { # KIND_OF_PLATFORM: manifest.json, with no kind field for the platform when empty
  python3 -I - "$new" "$1" <<'PY'
import json, os, sys
new, pf = sys.argv[1:]
files = []
for line in open(os.path.join(new, "urls.txt")):
    name, url = line.split()
    row = {"name": name, "kind": "package" if name.endswith("-api") else pf, "file": url.rsplit("/", 1)[1], "url": url}
    if not row["kind"]:
        del row["kind"]
    files.append(row)
json.dump({"version": "0.0.0", "files": files}, open(os.path.join(new, "manifest.json"), "w"), indent=2)
PY
}
manifest platform

mkdir "$stage/app"
cat >"$stage/app/main.roc" <<ROC
app [plugins] {
	pf: platform "$base/$pf_file",
	plugin: "$base/$api_file",
}

import plugin.BoinkPlugin exposing [Use]

plugins : List(Use)
plugins = []
ROC
check_platform "$stage/check-home" "$stage/check" "$new" roc-boink-plugin "$stage/app/main.roc" \
  || die "check_platform of roc-boink-plugin failed"
[ -x "$stage/app/main" ] || die "roc build made no $stage/app/main"
echo "[platform-check-test] ok: check_platform builds an app on roc-boink-plugin"

manifest ""
if log=$(check_platform "$stage/check-home" "$stage/check" "$new" roc-boink-plugin "$stage/app/main.roc" 2>&1); then
  die "check_platform passed on a manifest without the kind of roc-boink-plugin"
fi
grep -q 'no kind (platform or package) for roc-boink-plugin' <<<"$log" || { printf '%s\n' "$log" >&2; die "no kind message"; }
echo "[platform-check-test] ok: fetch_all fails on a bundle without a kind"
