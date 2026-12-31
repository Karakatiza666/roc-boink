#!/usr/bin/env bash
# `boink dev` on a DVUI app as an app author runs it with only roc and the release's boink
# (D3, docs/TEMPLATES_DESIGN.md 12.1): the app is made by `boink new --platform=dvui` and its
# header names the release URL of roc-boink-dvui-platform; no checkout is reachable from boink or
# the app (boink comes from the release's x86_64-linux archive, unpacked under WORK; the home is
# fresh; PATH has roc and /usr/bin:/bin only; no DISPLAY or WAYLAND_DISPLAY: the window host of
# the bundle runs the app on a script, `--script` with the `dev MS` step, no window).
#
# | Step | Edit                                  | Want                                              |
# |------|---------------------------------------|---------------------------------------------------|
# | 1    | none                                  | build 1 runs as the dev build (level 2): `+` x2   |
# | 2    | the `+` button's text (markup)        | `markup 1 with no build`; the host swaps it; 2    |
# | 3    | the `+` handler adds 2 (code)         | build 2 (level 1); the model kept; 2 + 2x2 = 6    |
#
# Usage: tests/release/dvui_dev_url_test.sh RELEASE_DIR [WORK]
#   RELEASE_DIR: a release (urls.txt, manifest.json, boink-VERSION-ARCH-linux.tar.gz of this machine and the
#   bundles), as scripts/release.sh and scripts/release-platforms.sh make it. BOINK=path uses
#   that boink in place of the archive's (copied out of the tree first). ROC: the roc (default
#   tools/roc/roc). Every step has a time limit; the whole test ends within 560 s.
. "$(dirname "$0")/../../scripts/roc-env.sh"
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT"
export TMPDIR=${TMPDIR:-$ROOT/.tmp/tmp}
mkdir -p "$TMPDIR"
[ $# -ge 1 ] && [ -f "$1/urls.txt" ] || { echo "usage: dvui_dev_url_test.sh RELEASE_DIR [WORK]" >&2; exit 2; }
rel=$(cd "$1" && pwd)
w=${2:-$ROOT/.tmp/dvui-dev-url}
case $w in /*) ;; *) w=$ROOT/$w ;; esac
roc=${ROC:-$ROOT/tools/roc/roc}
case $roc in /*) ;; *) roc=$ROOT/$roc ;; esac
# shellcheck source=scripts/release-lib.sh
. scripts/release-lib.sh
version=$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["version"])' "$rel/manifest.json") || exit 1
fails=0
bad() { echo "FAIL dvui-dev-url: $1"; fails=$((fails + 1)); }
ok() { echo "PASS dvui-dev-url: $1"; }
api= pid= serve_pid=
trap '[ -z "$pid" ] || kill "$pid" 2> /dev/null; [ -z "$api" ] || kill "$api" 2> /dev/null; [ -z "$serve_pid" ] || kill "$serve_pid" 2> /dev/null; true' EXIT

rm -rf "$w"
mkdir -p "$w/x" "$w/serve" "$w/rocbin"
ln -s "$roc" "$w/rocbin/roc"
if [ -n "${BOINK:-}" ]; then
	mkdir -p "$w/x/bin" && cp "$BOINK" "$w/x/bin/boink"
else
	arch=$(uname -m)
	tar -xzf "$rel/boink-$version-$arch-linux.tar.gz" -C "$w/x" || { echo "dvui-dev-url: no $arch-linux archive in $rel" >&2; exit 1; }
fi
boink=$w/x/bin/boink
# No checkout next to boink or the app: boink's own lookups (bin/../../platforms, ./platforms) find nothing.
[ ! -e "$w/x/../platforms" ] && [ ! -e "$w/platforms" ] || { echo "dvui-dev-url: $w has platforms/" >&2; exit 1; }
serve_dir "$rel" "$w/serve" || exit 1
RELEASE_NO_SEED=1 new_home "$w/home"
fetch_all "$w/home" "$w/serve" "$rel" || { echo "dvui-dev-url: cannot fetch the bundles of $rel" >&2; exit 1; }
kill "$serve_pid" 2> /dev/null; wait "$serve_pid" 2> /dev/null; serve_pid=
python3 -I tests/release/talon_fake_api.py "$rel" "$version" --port-file "$w/port" --deadline 560 2> "$w/api.log" &
api=$!
timeout 20 bash -c 'until [ -f "$1" ]; do sleep 0.1; done' _ "$w/port" || { echo "dvui-dev-url: the fake API did not start" >&2; exit 1; }
renv=(env -i PATH="$w/rocbin:/usr/bin:/bin" HOME="$w/home" XDG_CACHE_HOME="$w/home/.cache" TMPDIR="$TMPDIR")
if ! "${renv[@]}" BOINK_RELEASE_BASE="http://127.0.0.1:$(cat "$w/port")/Karakatiza666/roc-boink/releases/download/" timeout 120 "$boink" new "$w/app" --platform=dvui > "$w/new.log" 2>&1; then
	cat "$w/new.log"; echo "dvui-dev-url: boink new --platform=dvui failed" >&2; exit 1
fi
kill "$api" 2> /dev/null; wait "$api" 2> /dev/null; api=
url=$(url_of roc-boink-dvui-platform "$rel") || exit 1
grep -qF "platform \"$url\"" "$w/app/src/app.roc" && ok "boink new: the app names $url" || bad "boink new: the app does not name the release's DVUI URL"
tpl=$w/app/src/lib/components/Counter.boink steps=$w/steps.txt log=$w/dev.log
grep -q '>+</button>' "$tpl" && grep -q 'count = count + 1' "$tpl" || { echo "dvui-dev-url: Counter.boink changed (no + button)" >&2; exit 1; }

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

# The script is outside the app directory: writing it starts no build.
printf '%s\n' 'click button#inc' 'click button#inc' 'dev 400000' > "$steps"
(cd "$w/app" && exec "${renv[@]}" timeout 500 "$boink" dev --roc=roc --max-builds=2 --max-seconds=450 \
	-- --script "$steps") > "$log" 2>&1 &
pid=$!
step 400 '^dev start' "1: build 1 runs from the release bundle (no checkout, no host build)"
grep -q 'boink dev: dvui, level 2' "$log" && ok "1: level 2" || bad "1: not level 2: $(grep -m1 '^boink dev: dvui' "$log")"
sed -n '/^dev start/,/^$/p' "$log" | grep -q '>2</label>' && ok "1: two clicks: 2" || bad "1: no count 2 at the dev start"
sed -i 's#>+</button>#>plus</button>#' "$tpl"
step 30 'boink dev: markup 1 with no build' "2: a markup edit runs no build"
step 30 '\[host\] dev: markup 1 swapped' "2: the host swaps the markup"
step 10 '^dev swap' "2: the swap's tree"
sleep 0.5
sed -n '/^dev swap/,$p' "$log" | grep -q '>plus</button>' && sed -n '/^dev swap/,$p' "$log" | grep -q '>2</label>' && ok "2: the new text shows; the count stays" || bad "2: no \"plus\" after the swap"
sed -i 's#count = count + 1#count = count + 2#' "$tpl"
step 300 'boink dev: build 2 ok' "3: a handler edit builds"
step 30 '\[host\] dev: model kept \([0-9]+ bytes\)' "3: the model is kept over the build"
wait_for 30 'build 2\)' > /dev/null
sleep 1
sed -n '/build 2)/,$p' "$log" | sed -n '/^dev start/,/^$/p' | grep -q '>6</label>' && ok "3: the new handler runs on the kept model (6)" || bad "3: no count 6 at build 2's dev start"
touch "$w/app/src/app.roc"
code=0
wait "$pid" || code=$?
pid=
[ $code -eq 0 ] && ok "boink dev ends (exit 0)" || bad "boink dev exit $code"
grep -q 'cannot find platforms\|BOINK_DEV_LINK' "$log" && bad "boink dev looked for a checkout or a link script"
grep -q '^FAIL\|FAILED\|render law broken\|engine check:' "$log" && bad "the app's log has failures: $(grep -m3 'FAIL\|render law\|engine check' "$log")"
echo "dvui-dev-url: boink dev's lines:"
grep '^boink dev:\|\[host\] dev: \(markup\|model\)' "$log" | sed 's/^/  /'
[ $fails -eq 0 ] && echo "dvui-dev-url: pass" || { echo "dvui-dev-url: $fails failed (log $log)"; tail -30 "$log"; }
[ $fails -eq 0 ]
