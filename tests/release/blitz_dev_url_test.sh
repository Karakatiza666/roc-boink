#!/usr/bin/env bash
# `boink dev` on a Blitz app as an app author runs it with only roc and the release's boink
# (BD1, docs/TEMPLATES_DESIGN.md 12.1): the app is made by `boink new --platform=blitz` and its
# header names the release URL of roc-boink-blitz; no checkout is reachable from boink or the
# app (boink comes from the release's x86_64-linux archive, unpacked under WORK; the home is
# fresh; PATH has roc and /usr/bin:/bin only; no DISPLAY or WAYLAND_DISPLAY: the app runs
# headless with a harness script, no window).
#
# | Step | Edit                                  | Want                                              |
# |------|---------------------------------------|---------------------------------------------------|
# | 1    | none                                  | build 1 runs as the dev build (level 2): `+` adds |
# | 2    | the `+` button's text (markup)        | `markup 1 with no build`; the host swaps it       |
# | 3    | the `+` handler adds 2 (code)         | build 2 (level 1); the model kept; `+` adds 2     |
#
# Usage: tests/release/blitz_dev_url_test.sh RELEASE_DIR [WORK]
#   RELEASE_DIR: a release (urls.txt, manifest.json, boink-VERSION-x86_64-linux.tar.gz and the
#   bundles), as scripts/release.sh and scripts/release-platforms.sh make it. BOINK=path uses
#   that boink in place of the archive's (copied out of the tree first). ROC: the roc (default
#   tools/roc/roc). Every step has a time limit; the whole test ends within 560 s.
. "$(dirname "$0")/../../scripts/roc-env.sh"
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT"
export TMPDIR=${TMPDIR:-$ROOT/.tmp/tmp}
mkdir -p "$TMPDIR"
[ $# -ge 1 ] && [ -f "$1/urls.txt" ] || { echo "usage: blitz_dev_url_test.sh RELEASE_DIR [WORK]" >&2; exit 2; }
rel=$(cd "$1" && pwd)
w=${2:-$ROOT/.tmp/blitz-dev-url}
case $w in /*) ;; *) w=$ROOT/$w ;; esac
roc=${ROC:-$ROOT/tools/roc/roc}
case $roc in /*) ;; *) roc=$ROOT/$roc ;; esac
# shellcheck source=scripts/release-lib.sh
. scripts/release-lib.sh
version=$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["version"])' "$rel/manifest.json") || exit 1
fails=0
bad() { echo "FAIL blitz-dev-url: $1"; fails=$((fails + 1)); }
ok() { echo "PASS blitz-dev-url: $1"; }
api= pid= serve_pid=
trap '[ -z "$pid" ] || kill "$pid" 2> /dev/null; [ -z "$api" ] || kill "$api" 2> /dev/null; [ -z "$serve_pid" ] || kill "$serve_pid" 2> /dev/null; true' EXIT

rm -rf "$w"
mkdir -p "$w/x" "$w/serve" "$w/rocbin"
ln -s "$roc" "$w/rocbin/roc"
if [ -n "${BOINK:-}" ]; then
	mkdir -p "$w/x/bin" && cp "$BOINK" "$w/x/bin/boink"
else
	tar -xzf "$rel/boink-$version-x86_64-linux.tar.gz" -C "$w/x" || { echo "blitz-dev-url: no x86_64-linux archive in $rel" >&2; exit 1; }
fi
boink=$w/x/bin/boink
# No checkout next to boink or the app: boink's own lookups (bin/../../platforms, ./platforms) find nothing.
[ ! -e "$w/x/../platforms" ] && [ ! -e "$w/platforms" ] || { echo "blitz-dev-url: $w has platforms/" >&2; exit 1; }
serve_dir "$rel" "$w/serve" || exit 1
RELEASE_NO_SEED=1 new_home "$w/home"
fetch_all "$w/home" "$w/serve" "$rel" || { echo "blitz-dev-url: cannot fetch the bundles of $rel" >&2; exit 1; }
kill "$serve_pid" 2> /dev/null; wait "$serve_pid" 2> /dev/null; serve_pid=
python3 -I tests/release/talon_fake_api.py "$rel" "$version" --port-file "$w/port" --deadline 560 2> "$w/api.log" &
api=$!
timeout 20 bash -c 'until [ -f "$1" ]; do sleep 0.1; done' _ "$w/port" || { echo "blitz-dev-url: the fake API did not start" >&2; exit 1; }
renv=(env -i PATH="$w/rocbin:/usr/bin:/bin" HOME="$w/home" XDG_CACHE_HOME="$w/home/.cache" TMPDIR="$TMPDIR")
if ! "${renv[@]}" BOINK_RELEASE_BASE="http://127.0.0.1:$(cat "$w/port")/Karakatiza666/roc-boink/releases/download/" timeout 120 "$boink" new "$w/app" --platform=blitz > "$w/new.log" 2>&1; then
	cat "$w/new.log"; echo "blitz-dev-url: boink new --platform=blitz failed" >&2; exit 1
fi
kill "$api" 2> /dev/null; wait "$api" 2> /dev/null; api=
url=$(url_of roc-boink-blitz "$rel") || exit 1
grep -qF "platform \"$url\"" "$w/app/src/app.roc" && ok "boink new: the app names $url" || bad "boink new: the app does not name the release's Blitz URL"
tpl=$w/app/src/lib/components/Counter.boink ka=$w/ka.txt log=$w/dev.log
grep -q '>+</button>' "$tpl" && grep -q 'count = count + 1' "$tpl" || { echo "blitz-dev-url: Counter.boink changed (no + button)" >&2; exit 1; }

wait_for() { # seconds regex
	local t=0
	while [ $t -lt $(($1 * 10)) ]; do
		grep -qE "$2" "$log" 2> /dev/null && return 0
		kill -0 "$pid" 2> /dev/null || break
		sleep 0.1
		t=$((t + 1))
	done
	grep -qE "$2" "$log" 2> /dev/null
}
step() { if wait_for "$1" "$2"; then ok "$3"; else bad "$3 (no line matching '$2' within $1 s)"; fi; }

# The harness script is outside the app directory: its rewrites start no build.
printf '%s\n' 'expect text "b" "0"' 'click ".inc"' 'expect text "b" "1"' 'mark ready1' \
	'until 20000 expect text ".inc" "plus"' 'click ".inc"' 'expect text "b" "2"' 'mark swapped1' 'wait 60000' > "$ka"
(cd "$w/app" && exec "${renv[@]}" timeout 500 "$boink" dev --roc=roc --max-builds=2 --max-seconds=450 \
	-- --boink-check --boink-ui "$ka") > "$log" 2>&1 &
pid=$!
step 400 '^> mark ready1' "1: build 1 runs from the release bundle (no checkout, no host build)"
grep -q 'boink dev: blitz, level 2' "$log" && ok "1: level 2" || bad "1: not level 2: $(grep -m1 '^boink dev: blitz' "$log")"
grep -q 'scripts/blitz.sh\|cannot find platforms' "$log" && bad "1: boink dev looked for a checkout"
sed -i 's#>+</button>#>plus</button>#' "$tpl"
step 30 'boink dev: markup 1 with no build' "2: a markup edit runs no build"
step 30 '\[host\] dev: markup 1 swapped' "2: the host swaps the markup"
step 30 '^> mark swapped1' "2: the new text shows; the count stays"
printf '%s\n' 'expect text "b" "2"' 'expect text ".inc" "plus"' 'click ".inc"' 'expect text "b" "4"' 'mark done' 'wait 60000' > "$ka"
sed -i 's#count = count + 1#count = count + 2#' "$tpl"
step 300 'boink dev: build 2 ok' "3: a handler edit builds"
step 30 '\[host\] dev: model kept \([0-9]+ bytes\)' "3: the model is kept over the build"
step 30 '^> mark done' "3: the new handler runs on the kept model"
touch "$w/app/src/app.roc"
code=0
wait "$pid" || code=$?
pid=
[ $code -eq 0 ] && ok "boink dev ends (exit 0)" || bad "boink dev exit $code"
grep -q '^FAIL\|\[host\] FAIL\|\[host\] check:' "$log" && bad "the app's log has FAIL lines: $(grep -m3 'FAIL\|check:' "$log")"
echo "blitz-dev-url: boink dev's lines:"
grep '^boink dev:\|\[host\] dev: \(markup\|model\)' "$log" | sed 's/^/  /'
[ $fails -eq 0 ] && echo "blitz-dev-url: pass" || { echo "blitz-dev-url: $fails failed (log $log)"; tail -30 "$log"; }
[ $fails -eq 0 ]
